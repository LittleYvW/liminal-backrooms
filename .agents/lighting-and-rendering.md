# UE 级全实时光影管线与渲染工程铁律

所有光照方案必须 **100% 兼容运行时无限程序化地图生成**（流式分块 / 跨楼层 / Peripheral Shift），**严禁**依赖整图离线烘焙（`LightmapGI` / 静态大场景 `VoxelGI`）作为主流程。

---

## 1. 渲染器与底层资源上限基线（`project.godot`）

- **渲染器画质基线**：Forward+（Windows D3D12）、16× 各向异性过滤、Soft Medium 软阴影滤波（`quality = 2`，配合 `TAA` 时间收敛与物理 PCSS `light_size = 0.30` / `shadow_blur = 1.45` 消除近接触阶梯锯齿并保留近实远虚柔边）、**Screen-Space Contact Shadows**（`shadow_length = 2`、`surface_thickness = 0.075`）、**Multi-Bounce Occlusion**、**Full-Res SSAO**（`quality = 2`）+ **Half-Res High SSIL**（`quality = 3`，4 轮模糊）+ **Half-Res Hi-Z SSR**（`48` 步）、**64³ VolumetricFog**（`temporal_reprojection_amount = 0.92`）、**TAA + Debanding**、Screen-Space Roughness Limiter、Low Bokeh + Jitter DoF、Software Occlusion Culling（`use_occlusion_culling = true`）、`reflection_size = 128`。
- **位置阴影图集高精配比铁律（兼顾近身零阶梯锯齿与防丢阴影穿墙）**：
  - `atlas_size = 8192`（16-bit），四象限细分配置为：
    - `atlas_quadrant_0_subdiv = 2`（4 槽 @ `2048×2048`）
    - `atlas_quadrant_1_subdiv = 2`（4 槽 @ `2048×2048`）
    - `atlas_quadrant_2_subdiv = 3`（16 槽 @ `1024×1024`）
    - `atlas_quadrant_3_subdiv = 4`（64 槽 @ `512×512`）
  - 总计 **88 个高精阴影槽**（含 **8 个 `2048×2048` 近身槽**）。配合单灯盘单 `SHADOW_CUBE` `OmniLight3D` 与分楼层 + 2D 网格可见性/视锥灯光裁剪，将活跃阴影灯稳定压在 **`20–32` 盏**（`< 38%` 图集占用），既消除近处门框/墙脚 PCSS 阴影纹素阶梯锯齿，又杜绝阴影槽溢出导致的无阴影穿墙漏光与旋转/抬头阴影跳变。
- **D3D12 描述符堆与 Jolt 物理上限铁律（防止远距探索黑屏与穿墙）**：
  - `rendering/rendering_device/d3d12/max_resource_descriptors = 524288`。在 Godot 4.8 的 D3D12 实机测试中，连续跨区块并转动视角可耗尽原先的 `262144` 个资源描述符。此时 Forward+ 无法绑定 `set (1)`，部分视角会整帧变黑。阴影图集仍为 88 槽（`8×2048 + 16×1024 + 64×512`）。
  - `physics/jolt_physics_3d/limits/max_bodies = 32768`（默认 `10240` 在多区块密集隔断中会逼近上限导致新墙体丢失物理碰撞）。

---

## 2. 室内实时 GI 与环境后处理栈（`tools/assemble_level0_infinite.gd`）

- **严禁启用 `SDFGI`**（`sdfgi_enabled = false`）：封闭单色室内隔断中，`SDFGI` 存在“开遮挡出墙面水平探针条带、关遮挡穿墙漏光”的结构性两难，且大地图流式移动易发生级联漂移。
- **像素级深度遮挡间接光栈**：
  - **半分辨率高质量 `SSIL`（双边上采样 + `TAA`）**：`radius = 1.4`、`intensity = 0.70`、`sharpness = 0.98`、`normal_rejection = 1.0`（`quality = 3`、`blur_passes = 4`）—— 半径严格收束在单格 `2.40m` 内，防止屏幕空间稀疏采样跨过 `0.32m` 薄墙抓到邻室亮墙/高亮灯罩造成烟雾状漏光或大半径遮蔽压黑暗室，同时保留拐角与门洞的克制黄墙溢色。
  - **全分辨率稳定克制 `SSAO`**：`radius = 0.85`、`intensity = 1.65`、`power = 1.65`、`light_affect = 0.28`（切忌把 `SSAO` 推到极端强力去硬拉墙脚阴影，否则叠加 `multi_bounce_occlusion` 在俯仰角切换时会出现剧烈明暗跳变）。
  - **半分辨率 `Hi-Z SSR`（配合 `TAA`）**：`max_steps = 48`、`fade_in = 0.12`、`depth_tolerance = 0.18`，用于扶手、踢脚/防撞条以及地毯稀疏潮湿核心的低掠射湿绒反光；地毯主体（约 `74%`）保持干燥高粗糙度（`0.92–0.99`、`SPECULAR = 0.05`）纯哑光，仅在二次羽化的稀疏潮湿核心柔和回落至湿绒缎面区间（`ROUGHNESS 0.50–0.74`、`SPECULAR ≤ 0.26`，保留 `76%` 短绒法线打散镜面感），呈现真实湿润绒面反光而无生硬积水水岸线。
  - **动态高光探针 `DynamicReflectionProbe`**：`size = 26×3.1×26m`、`max_distance = 22m`，跟随玩家跨约 `16m` 移动并 `UPDATE_ONCE`（避免每过一个区块都全量刷新导致帧抖动），**必须设为 `AMBIENT_DISABLED`（`ambient_color_energy = 0.0`）**，仅提供高光反射回退而不冲淡暗角阴影。
  - **极克制环境底噪**：暖橄榄黄 `ambient_light_energy = 0.056`（严格 `≤ 0.06`），确保无灯凹室深沉压抑但不死黑，仍可隐约辨认暗部壁纸与防撞条层次。
  - **色调映射与体积雾**：`AgX`（`exposure = 1.08`、`white = 7.2`、`contrast = 1.26`）；低密度 `VolumetricFog`（`density = 0.0068`、`length = 38.0`、`temporal_reprojection_amount = 0.92`）；高阈值微辉光（`hdr_threshold = 1.18`、`bloom = 0.075`）。

---

## 3. 墙脚地面接触阴影铁律（`blend_mul` 裙边方案）

实机验证证实 Godot 4 Forward+ 存在两项关键渲染特性：
1. **`Decal` 节点不会投射到自定义 `.gdshader` 表面**（例如 `shaders/level0_carpet.gdshader`），因此严禁依赖 `Decal` 补充地毯上的墙脚阴影。
2. **屏幕空间 `SSAO` 在低头俯看（`-42°..-48°`）时墙脚遮蔽会显著衰减**，抬头至平视时才突然恢复。

**标准解决方案（视角 100% 无关）**：
- 为所有 OG 墙体、端头、16cm L 型外角与方柱预制件配套贴地 `+2.5mm` 的接触阴影裙边模型（`floor_ao_wall_240.glb`、`floor_ao_endcap.glb`、`floor_ao_corner_16.glb`、`floor_ao_pillar_48.glb`）。
- 着色器 `shaders/level0_floor_ao_skirt.gdshader` 必须使用：
  ```glsl
  render_mode blend_mul, depth_draw_never, unshaded, cull_back, fog_disabled;
  ```
  - `blend_mul` 直接正片叠底在已完成光影的地毯画面上，通过紧贴墙根 `2–5cm` 的压缝暗线与干净收束的外缘衰减（`22cm` 归零、无宽灰晕）锁定墙脚接地，且不破坏地毯法线与短绒质感；
  - `fog_disabled` 防止 `VolumetricFog` 给 `vec3(1.0)` 外缘染出灰框；
  - 导入脚本对其关闭 `cast_shadow` 并将 `gi_mode` 设为 `GI_MODE_DISABLED`。

---

## 4. 灯具光源结构与淡出铁律（`tools/build_modular_kit.gd`）

每盏点亮的无限迷宫嵌入式荧光灯盘（`mod_troffer_og_lit.tscn` / `mod_troffer_og_aged.tscn`）采用单灯高精度线性立方体阴影方案（归档单房间 `room0_archive` 保留原双层 `AreaLight3D` + `OmniLight3D` 基线）：

1. **无限迷宫统一荧光主光源 `OmniLight3D`（`FluorescentMainLight`，`SHADOW_CUBE`）**：
   - 安装高度 `Y = -0.055m`（贴近灯罩平面并低于墙顶收边条底部）：利用余弦定律自然抑制紧邻吊顶矿棉板过曝，同时以 `90°` 无畸变线性立方体阴影（**严禁** `SHADOW_DUAL_PARABOLOID` 与大角度 `SpotLight3D`）彻底杜绝走廊弧形截光边、远墙顶沿暗带与大角度透视畸变，并将每灯盘阴影灯数减半。
   - **阴影偏移与物理 PCSS 半影铁律**：Godot 4 `OmniLight3D` 立方体阴影存储径向欧氏深度，**严禁**直接沿用 `AreaLight3D`/`SpotLight3D` 的极小 `shadow_bias`（`0.018–0.020` 会导致掠射前景墙出现 45° 斜向同心自阴影条纹）；采用 `light_size = 0.30`、`shadow_bias = 0.08`、`shadow_normal_bias = 0.95`、`shadow_blur = 1.45` 配合 `8×2048` 近身阴影槽、`TAA`、加长 **Screen-Space Contact Shadows**（`shadow_length = 2`、`blur = 0.30`）与 `FloorContactAO`（端头/转角略高于平墙的贴边压缝），在零自阴影条纹与零墙脚阶梯锯齿前提下同时实现**门洞墙角 `0–15cm` 紧实照片级暗角根**与**向外平滑扩张的荧光灯宽柔斜向半影**。
   - 参数基线：正常 `energy = 1.98` / 老化 `1.15`，`omni_range = 9.5m`，`omni_attenuation = 1.54`，`light_size = 0.30`，`light_specular = 0.85`，`shadow_bias = 0.08`，`shadow_normal_bias = 0.95`，`shadow_blur = 1.45`，开启 Contact Shadows（`blur = 0.30`）与体积雾注入（`0.48` / `0.32`）。
   - 淡出：`distance_fade_begin = 30.0m`、`distance_fade_shadow = 31.0m`、`length = 6.0m`。
2. **归档单房间双层基线（`mod_troffer_lit.tscn`）**：
   - 保留 `AreaLight3D`（`FluorescentAreaLight`，`energy = 5.2`、`area_range = 10.5m`）+ 吊顶补光 `OmniLight3D`（`FluorescentBounceLight`，`SHADOW_CUBE`，`energy = 0.88`）。
3. **淡出顺序铁律**：
   - **所有室内隔断光源必须满足 `distance_fade_shadow >= distance_fade_begin`**，严禁阴影先于灯光熄灭导致远距无阴影穿墙漏光。
   - 主光源满亮距离（`30m`）须大于迷宫最大直线视距（`~28m`），彻底杜绝“远端灯罩发光但下方走廊全黑”的穿帮。

---

## 5. 粒子规范

- 悬浮微尘（`AtmosphericDustMotes`）必须使用实体毫米级 `QuadMesh`（`7mm × 7mm`）并在材质中开启 **`billboard_keep_scale = true`**，防止缩放失效形成巨型雾团。
