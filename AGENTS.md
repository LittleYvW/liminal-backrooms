# AGENTS.md

本文件为本仓库的通用开发、美术与工程规范，供任意开发者环境下的 AI Agent 与协作者遵循。

---

## 1. 项目定位与概念参考

- **核心技术栈**：**Godot 4.8+（Forward+ / Jolt Physics）** + **Blender 5.x（`.blend` → glTF 2.0 `.glb`）** + **Python 3（NumPy / Pillow）** 离线 PBR 贴图工具链。
- **世界观与视觉参考**：[The Backrooms Wiki — Normal Levels (Cluster I)](https://backrooms-wiki.wikidot.com/normal-levels-i)
  - 当前样板以 [Level 0 — "The Lobby"](https://backrooms-wiki.wikidot.com/level-0) 为基准（单调泛黄壁纸、潮湿短绒地毯、商业矿棉板吊顶与嵌入式荧光灯盘），所有架构与资产规范面向 Cluster I 后续常规层级（如 Level 1、Level 2 等）平滑扩展。
- **美学与画质要求**：
  - **Unreal Engine 级写实直出**：追求 UE5 ArchViz / 真实摄影级 PBR 光影（`AgX` 色调映射、物理尺度、克制光学景深与高阈值微辉光）。**禁止**使用廉价 VHS/CRT 滤镜或堆砌恐怖杂物/血迹掩盖材质与布光瑕疵。
  - **克制的阈限空间感（Liminal Space）**：通过异常空旷且精准的商业建筑秩序、克制的潮湿与老化细节（地毯隐约湿润反光斑块、墙脚毛细受潮、实体倒角踢脚线、极少量墙插、局部微错位/泛黄矿棉板）及明暗空间节奏营造压迫感。
  - **极简纯净漫游**：默认无 HUD、无调试面板、纯第一人称写实漫游（`WASD` 平滑移动、鼠标阻尼视角、`Shift` 快步切换、35mm 等效 `66°` FOV、眼高 `1.62m`）。音频与交互仅在明确需求时按需引入。

---

## 2. UE 级全实时光影管线规范（兼顾程序化大地图）

所有光照方案必须 **100% 兼容运行时自由程序化地图生成**（Grid / WFC / 流式分块），**严禁**依赖整图离线烘焙（`LightmapGI` / 静态大场景 `VoxelGI`）作为主流程。

### 2.1 实时渲染与全局光照配置
- **渲染器基线**（见 `project.godot`）：Forward+、16× 各向异性过滤、8192 位置阴影图集（16-bit）、Soft High 阴影滤波、**Screen-Space Contact Shadows**、**Multi-Bounce Occlusion**、**Full-Res SSAO / SSIL / Hi-Z SSR**、**128³ VolumetricFog**、**TAA + Debanding**。
- **室内 GI 选型铁律（避免穿墙漏光与墙面横带）**：
  - **关闭 `SDFGI`**（`sdfgi_enabled = false`）：在封闭单色室内隔断场景下，Godot 的 `SDFGI` 存在“开 `sdfgi_use_occlusion` 导致平直墙面出现水平探针条带、关 `sdfgi_use_occlusion` 导致探针穿墙漏光”的两难，且大地图移动易有级联漂移。
  - **采用像素级深度遮挡间接光栈**：**全分辨率 `SSIL`**（`radius ≈ 6.0`、`intensity ≈ 2.0`，严格依据深度缓冲计算局部间接溢色，零穿墙漏光、零横带）+ **Full-Res `SSAO` + Albedo `Multi-Bounce Occlusion`** + **Full-Res `Hi-Z SSR`** + **局部盒投影 `ReflectionProbe`** + **极克制环境底噪**（`ambient_light_energy ≤ 0.06`，防止无灯暗角死黑）+ **极低密度 `VolumetricFog`**（`density ≈ 0.006`）。
- **灯具双层光源结构**（封装在灯具预制件如 `scenes/modules/mod_troffer_lit.tscn` 中）：
  1. **主面光 `AreaLight3D`**：提供真实矩形 LTC 高光、PCSS 软阴影与 Contact Shadows；安装高度须低于墙顶收边条底部（如 `Y = -0.048` 相对吊顶），避免收边条投出水平暗带。
  2. **散射/洗墙补光 `OmniLight3D`**：必须使用线性 **`SHADOW_CUBE`**（`light_size = 0.0`，收紧 `shadow_bias ≈ 0.025`、`shadow_normal_bias ≈ 0.55`），**严禁**对低面数墙体使用 `SHADOW_DUAL_PARABOLOID`。
  3. **程序化可扩展预算**：所有模块内光源必须启用 **`distance_fade_enabled = true`**（如 `begin = 18m`、`shadow = 14m`、`length = 6m`），保证大地图流式生成时自动裁剪灯光与阴影开销。
- **粒子规范**：空气微尘等 `GPUParticles3D` 须使用实体毫米级 `QuadMesh`（如 `7mm`）并在材质上启用 **`billboard_keep_scale = true`**，防止粒子缩放失效形成巨型雾团。

---

## 3. 程序化地图与模块化建筑规范

所有场景必须由可复用的标准模块化 `.tscn` 预制件拼装，确保当前单房间验证的资产与光影基线可直接接入未来的 Grid / WFC / 区块程序化生成器。

### 3.1 刚性建筑模数与防漏光几何铁律
- **网格模数**：平面单元格 **`2.40m × 2.40m`**（严格整除标准 `0.60m × 1.20m` 商业矿棉板与 2×4ft 荧光灯盘，零裁切）；Level 0 标准净高 **`2.80m`**。
- **实体厚度与微几何剪影**：
  - 实心墙体厚 **`0.32m`**，承重方柱 **`0.48m × 0.48m`**；
  - 所有外露垂直阳角须具备 **`4–6mm` 实体倒角**，墙脚配**三段式 45° 斜倒角实体踢脚线**，吊顶采用**真实 3D 凸起金属 T 型龙骨 + 内嵌 14mm 矿棉板**（禁止用平面贴图替代关键建筑剪影）。
- **杜绝阴影漏光与 Z-Fighting**：
  - **墙面细分铁律**：Godot 4.8 的 180° 半球 `AreaLight3D` 阴影底层采用非线性抛物面投影，未细分的大面墙会在阴影空间发生弧形弯曲导致 T 型墙交界出现半圆形漏光。**所有墙体、端头与方柱立面必须细分至单格 `≤ 0.35m`（如 `2.4m × 2.8m` 按 `8 × 8` 细分）**。
  - **暗腔气密封闭**：所有墙体与端头顶部须附带隐藏于矿棉板上方的**暗腔隔断挡板（Plenum Baffle，`Y = 2.825..3.36m`）**与底板裙边，配合吊顶气密顶板与外墙角封口块完全阻断跨隔断翻越漏光。
  - **零重叠对接**：外墙置于净空边界外侧，隔断尽头使用独立 `mod_wall_endcap` 平齐封口，避免共面穿插闪烁。
  - **吊顶防阴影噪点**：灯盘在 `2.4m` 单元内退让墙面 `0.60m` 居中排布；细金属 T 型龙骨与发光亚克力灯罩关闭阴影图投射（`SHADOW_CASTING_SETTING_OFF`），微缝由 Contact Shadows 与 SSAO 表现。

### 3.2 枢轴与无缝材质约定
- **枢轴（Pivot）统一**：墙/端头/柱 = 底面中心 `(0, 0, 0)`；地面 = 顶面中心 `(0, 0, 0)`；吊顶 = 龙骨底面中心 `(0, 0, 0)`。
- **预制件自包含**：每个 `scenes/modules/mod_*.tscn` 独立组合 `.glb` 视觉实例、Jolt `StaticBody3D` 碰撞体与对应光源，程序化生成器只需按 `2.40m` 网格实例化与 90° 旋转拼接即可。
- **世界空间防重复 Shader**：墙面、地面、吊顶等大面积重复模块必须通过世界空间坐标驱动低频陈旧色差、潮湿水渍（双互质旋转无缝噪声掩码）、墙脚高度受潮渐变与单块网格哈希微差，确保无限程序化拼接绝无平铺接缝或重复感。

---

## 4. Godot + Blender 统一资产工作流

### 4.1 职责边界与目录约定
| 目录 / 文件 | 职责与约定 |
| :--- | :--- |
| `source_assets/blender/*.blend` | Blender 可编辑源工程（`source_assets/.gdignore` 阻止 Godot 后台重复导入 `.blend`），使用相对贴图路径 |
| `assets/models/*.glb` | **唯一**引擎 3D 模型交换格式（glTF 2.0 二进制）；禁止使用 Godot 私有 `.res` 网格替代源模型 |
| `assets/textures/*.png` | 2K 标准独立通道 PBR 贴图（sRGB Albedo、OpenGL `+Y` Normal、Linear Roughness / AO），可随时 1:1 替换为外部扫描贴图 |
| `shaders/*.gdshader` & `materials/mat_*.tres` | Godot 世界空间自定义着色器与外部权威材质库 |
| `scenes/modules/mod_*.tscn` | 可复用的 `2.4m` 模块化预制件（直接实例化 `assets/models/*.glb`） |
| `scenes/main/` & `scenes/player/` | 主场景、环境光影配置与第一人称角色 |
| `tools/` | 离线贴图生成、Blender 建模/导出脚本、Godot 后导入与场景装配工具 |

### 4.2 Blender 导出与 Godot 导入硬规约
1. **Blender 建模与导出**：
   - 场景单位保持 `METRIC`、`scale_length = 1.0`（`1 unit = 1m`），待导出对象统一置于 `ExportKit` 集合。
   - 材质槽严格使用与 Godot 材质库一致的 `mat_<name>` 命名（如 `mat_wallpaper`、`mat_carpet`、`mat_baseboard`、`mat_tbar`、`mat_ceiling_tile`、`mat_troffer_lit`、`mat_troffer_unlit`、`mat_outlet`、`mat_plenum_black`）。
   - glTF 导出参数须为：`export_format="GLB"`、`export_yup=True`、`export_apply=True`、`export_normals=True`、`export_tangents=True`、`export_materials="EXPORT"`、`export_image_format="NONE"`（保留材质槽名，且不把 2K 贴图重复打包进每个 `.glb`）。
2. **Godot `.glb.import` 后处理**：
   - 所有模型 `.glb.import` 必须绑定 **`import_script/path="res://tools/glb_post_import.gd"`**，在导入期自动将 `mat_*` 材质槽覆写为 `res://materials/<name>.tres`、设为 `GI_MODE_STATIC` 并应用龙骨/灯罩阴影开关。
   - 建筑模块 `.glb.import` 必须保持 **`meshes/generate_lods=false`** 与 **`meshes/create_shadow_meshes=false`**，防止自动减面破坏 `8×8` 防漏光细分。
3. **贴图导入与抗摩尔纹**：
   - 所有 3D PBR 贴图 `.png.import` 必须开启 `mipmaps/generate=true`、`compress/mode=2`（`high_quality=true`），法线贴图开启 `compress/normal_map=1`。
   - 地面/织物等大面积高频表面**禁止**使用高对比度严格周期光栅纹理；粗糙度贴图须启用 Godot 原生 Normal-to-Roughness Mipmap 联动（`roughness/mode=2` + `roughness/src_normal`），并在片元 Shader 中结合视距、掠射角与 `dFdx/dFdy` 像素足迹平滑衰减法线并补偿微粗糙度，彻底杜绝移动时的摩尔纹。

---

## 5. 通用命令与验证清单

前提：目标开发环境已将 `godot`（4.8+）、`blender`（5.x+）和 `python`（安装 `numpy`、`pillow`）加入系统/用户 `PATH`，以下命令均在仓库根目录执行：

```bash
# 1. 重新生成 2K 无缝 PBR 贴图与有机潮湿掩码
python tools/generate_pbr_textures.py

# 2. 从代码重建 Blender 源工程并导出全部 .glb
blender --background --python tools/build_blender_kit.py

# 3. 在 Blender 手动编辑 source_assets/blender/level0_modular_kit.blend 后批量重导出 .glb
blender --background source_assets/blender/level0_modular_kit.blend --python tools/export_blender_to_glb.py

# 4. Godot 无头导入资产、重建模块预制件并装配主场景
godot --headless --import --path .
godot --headless --path . --script res://tools/build_modular_kit.gd
godot --headless --path . --script res://tools/assemble_level0_room.gd

# 5. 无头零报错启动自检 / 启动交互运行
godot --headless --path . --quit-after 2
godot --path .
```

### 变更验收清单（提交前必查）
- [ ] `godot --headless --path . --quit-after 2` 无资源缺失、脚本或着色器报错。
- [ ] 新增/修改 `.glb` 均已绑定 `res://tools/glb_post_import.gd` 且建筑墙体关闭 LOD 减面。
- [ ] 新增/修改 3D 贴图均已开启 Mipmap 与正确的法线/粗糙度导入配置。
- [ ] 实机画面重点检查：**隔断 T 型墙角与墙顶无任何漏光**、**单色墙面无水平条带**、**低掠射角行走时地面无摩尔纹闪烁**。
- [ ] 清理临时缓存，不提交 `.godot/`、`__pycache__/`、`*.blend1` 等本地产物。
