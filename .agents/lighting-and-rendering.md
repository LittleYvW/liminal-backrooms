# UE 级全实时光影管线与渲染工程铁律

所有光照方案必须 **100% 兼容运行时无限程序化地图生成**（流式分块 / 跨楼层 / Peripheral Shift），**严禁**依赖整图离线烘焙（`LightmapGI` / 静态大场景 `VoxelGI`）作为主流程。

---

## 1. 渲染器与底层资源上限基线（`project.godot`）

- **渲染器画质基线**：Forward+（Windows D3D12）、16× 各向异性过滤、Soft High 软阴影滤波（`quality = 4`）、**Screen-Space Contact Shadows**（`surface_thickness = 0.065`）、**Multi-Bounce Occlusion**、**Full-Res SSAO / SSIL / Hi-Z SSR**、**128³ VolumetricFog**、**TAA + Debanding**、Screen-Space Roughness Limiter。
- **位置阴影图集扩容铁律（防止丢阴影穿墙/穿板与“抬头阴影才出来”）**：
  - `atlas_size = 8192`（16-bit），四象限细分必须配置为：
    - `atlas_quadrant_0_subdiv = 2`（4 槽 @ `2048×2048`）
    - `atlas_quadrant_1_subdiv = 3`（16 槽 @ `1024×1024`）
    - `atlas_quadrant_2_subdiv = 4`（64 槽 @ `512×512`）
    - `atlas_quadrant_3_subdiv = 4`（64 槽 @ `512×512`）
  - 总计 **148 个高精阴影槽**（远超默认 88 槽）。配合分楼层灯光裁剪将视锥相交阴影灯稳定压在 **`50–76` 盏**（`< 52%` 图集占用），杜绝阴影槽溢出导致的无阴影穿墙漏光与旋转/抬头阴影跳变。
- **D3D12 描述符堆与 Jolt 物理上限铁律（防止远距探索黑屏与穿墙）**：
  - `rendering/rendering_device/d3d12/max_resource_descriptors = 524288`。在 Godot 4.8 的 D3D12 实机测试中，连续跨区块并转动视角可耗尽原先的 `262144` 个资源描述符。此时 Forward+ 无法绑定 `set (1)`，部分视角会整帧变黑。阴影图集仍为 148 槽。
  - `physics/jolt_physics_3d/limits/max_bodies = 32768`（默认 `10240` 在多区块密集隔断中会逼近上限导致新墙体丢失物理碰撞）。

---

## 2. 室内实时 GI 与环境后处理栈（`tools/assemble_level0_infinite.gd`）

- **严禁启用 `SDFGI`**（`sdfgi_enabled = false`）：封闭单色室内隔断中，`SDFGI` 存在“开遮挡出墙面水平探针条带、关遮挡穿墙漏光”的结构性两难，且大地图流式移动易发生级联漂移。
- **像素级深度遮挡间接光栈**：
  - **全分辨率 `SSIL`**：`radius = 5.8`、`intensity = 1.85`、`sharpness = 0.90`、`normal_rejection = 0.94` —— 严格依据深度缓冲在门洞与拐角产生真实黄墙溢色，零穿墙漏光、零横带。
  - **稳定克制 `SSAO`**：`radius = 0.85`、`intensity = 1.65`、`power = 1.65`、`light_affect = 0.28`（切忌把 `SSAO` 推到极端强力去硬拉墙脚阴影，否则叠加 `multi_bounce_occlusion` 在俯仰角切换时会出现剧烈明暗跳变）。
  - **全分辨率 `Hi-Z SSR`**：`max_steps = 96`、`fade_in = 0.12`、`depth_tolerance = 0.18`，呈现潮湿地毯隐约反光。
  - **动态高光探针 `DynamicReflectionProbe`**：跟随玩家区块移动并 `UPDATE_ONCE`，**必须设为 `AMBIENT_DISABLED`（`ambient_color_energy = 0.0`）**，仅提供高光反射回退而不冲淡暗角阴影。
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
  - `blend_mul` 直接正片叠底在已完成光影与 SSR 的地毯画面上，不破坏地毯法线与湿润高光；
  - `fog_disabled` 防止 `VolumetricFog` 给 `vec3(1.0)` 外缘染出灰框；
  - 导入脚本对其关闭 `cast_shadow` 并将 `gi_mode` 设为 `GI_MODE_DISABLED`。

---

## 4. 灯具双层光源结构与淡出铁律（`tools/build_modular_kit.gd`）

每盏点亮的嵌入式荧光灯盘（`mod_troffer_og_lit.tscn` / `mod_troffer_og_aged.tscn`）封装双层物理光源：

1. **主面光 `AreaLight3D`（`FluorescentAreaLight`）**：
   - 安装高度 `Y = -0.048m`（低于墙顶收边条底部，避免收边条投出水平暗带），尺寸 `0.54m × 1.14m`，绑定双管亮度纹理（`troffer_area_tex.png` / `troffer_area_aged_tex.png`）。
   - 参数基线：正常 `energy = 6.8` / 老化 `4.0`，`area_range = 10.8m`，`attenuation = 1.72`，`shadow_bias = 0.016`，`shadow_normal_bias = 0.42`（不可过低如 `0.18`，否则墙面出现微弱斜向自阴影波纹），开启 Contact Shadows。
   - 淡出：`distance_fade_begin = 30.0m`、`distance_fade_shadow = 31.0m`、`length = 6.0m`。
2. **天花板/洗墙间接补光 `OmniLight3D`（`FluorescentBounceLight`）**：
   - 下探至 `Y = -0.38m` 以自然照亮周围暖米白矿棉板吊顶并柔和过渡亮暗边界。
   - **必须使用线性 `SHADOW_CUBE`**（`light_size = 0.0`，**严禁**使用 `SHADOW_DUAL_PARABOLOID`）。
   - 参数基线：正常 `energy = 0.72` / 老化 `0.40`，`omni_range = 8.4m`，`attenuation = 1.66`，`shadow_bias = 0.018`，`shadow_normal_bias = 0.38`。
   - 淡出：`distance_fade_begin = 20.0m`、`distance_fade_shadow = 21.0m`、`length = 5.0m`。
3. **淡出顺序铁律**：
   - **所有室内隔断光源必须满足 `distance_fade_shadow >= distance_fade_begin`**，严禁阴影先于灯光熄灭导致远距无阴影穿墙漏光。
   - `AreaLight3D` 满亮距离（`30m`）须大于迷宫最大直线视距（`~28m`），彻底杜绝“远端灯罩发光但下方走廊全黑”的穿帮。

---

## 5. 粒子规范

- 悬浮微尘（`AtmosphericDustMotes`）必须使用实体毫米级 `QuadMesh`（`7mm × 7mm`）并在材质中开启 **`billboard_keep_scale = true`**，防止缩放失效形成巨型雾团。
