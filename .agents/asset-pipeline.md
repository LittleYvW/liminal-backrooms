# Godot + Blender + Python 统一资产管线与导入规约

本文件定义项目目录职责边界、Blender 建模导出参数、Godot `.glb.import` / `.png.import` 强制配置及抗摩尔纹规则。

---

## 1. 目录职责边界与当前资产规模

| 目录 / 文件 | 职责与约定 | 当前规模 |
| :--- | :--- | :--- |
| `source_assets/blender/level0_modular_kit.blend` | Blender 5.x 可编辑源工程（`source_assets/.gdignore` 阻止 Godot 后台重复导入 `.blend`），使用相对贴图路径 | 1 源工程 |
| `assets/models/*.glb` | **唯一**引擎 3D 模型交换格式（glTF 2.0 二进制）；禁止使用 Godot 私有 `.res` 网格替代源模型 | 33 个 `.glb` |
| `assets/textures/*.png` | 2K 标准独立通道 PBR 贴图（sRGB Albedo、OpenGL `+Y` Normal、Linear Roughness / AO）及墙脚接触遮蔽贴图，可随时 1:1 替换为外部扫描贴图 | 54 张 `.png` |
| `shaders/*.gdshader` & `materials/mat_*.tres` | Godot 世界空间自定义着色器与外部权威材质库 | 6 着色器 / 27 材质 |
| `scenes/modules/mod_*.tscn` | 自包含 `2.4m` / `4.8m` 模块化预制件（直接实例化 `.glb` + 碰撞体 + 光源） | 32 个预制件 |
| `scenes/main/` & `scenes/player/` | 主场景（`level0_infinite.tscn`）、归档场景（`room0_archive.tscn`）与第一人称角色 | 2 主场景 + 角色 |
| `scripts/` | 无限 3D 世界流式生成器（`level0_world.gd`）、异步区块合批与遮挡构建器（`level0_chunk_batcher.gd`）与角色控制器（`player_controller.gd`） | 3 核心脚本 |
| `tools/` | 离线贴图生成、Blender 建模/导出、导入合规检查、后导入钩子与场景装配脚本 | 8 工具脚本 |

---

## 2. Blender 建模与 glTF 2.0 导出硬规约

1. **单位与集合**：场景单位保持 `METRIC`、`scale_length = 1.0`（`1 unit = 1m`），待导出对象统一置于 `ExportKit` 集合。
2. **材质槽严格对齐 Godot 材质库**：所有网格材质槽命名必须与 `materials/mat_<name>.tres` 严格一致：
   - 墙面/装饰：`mat_wallpaper`、`mat_wallpaper_{arrow,dots,stripes,plain}[_base]`、`mat_baseboard`、`mat_baseboard_pale`、`mat_bumper_rail`、`mat_outlet`、`mat_handrail`
   - 地面/吊顶/灯具：`mat_carpet`、`mat_tbar`、`mat_ceiling_tile`、`mat_hvac_vent`、`mat_troffer_{lit,aged,unlit}`、`mat_plenum_black`
   - 墙脚接触阴影裙边：`mat_floor_ao_{wall,endcap,corner16,pillar}`
3. **glTF 导出固定参数**（见 `tools/build_blender_kit.py`、`tools/export_blender_to_glb.py`）：
   - `export_format="GLB"`、`export_yup=True`、`export_apply=True`
   - `export_normals=True`、`export_tangents=True`
   - `export_materials="EXPORT"`、`export_image_format="NONE"`（保留材质槽名，绝不将 2K 贴图重复打包进每个 `.glb`）

---

## 3. Godot 模型导入后处理规约（`.glb.import`）

- **绑定后导入脚本**：所有模型 `.glb.import` 必须绑定 **`import_script/path="res://tools/glb_post_import.gd"`**，在导入期自动执行：
  1. 将 `mat_*` 材质槽统一覆写为外部权威材质 `res://materials/<name>.tres`；
  2. 为常规建筑网格设为 `GI_MODE_STATIC`；
  3. 对 `ceiling_tbar`、`troffer_diffuser`、`ceiling_hvac` 与 `floor_ao_` 自动关闭阴影图投射（`SHADOW_CASTING_SETTING_OFF`）；
  4. 对 `floor_ao_` 额外设置 `gi_mode = GI_MODE_DISABLED` 以免干扰间接光。
- **严禁自动减面**：所有建筑模块 `.glb.import` 必须保持 **`meshes/generate_lods=false`** 与 **`meshes/create_shadow_meshes=false`**，防止减面破坏 `8×8` 防漏光细分拓扑。

---

## 4. 贴图导入合规与抗摩尔纹铁律（`.png.import`）

- **统一合规检查工具**：新增或重新导入任意 `.png` / `.glb` 后，必须运行 `python tools/configure_imports.py` 自动校验并修复全部 `.import` 参数，再执行 `godot --headless --import --path .`。
- **3D 贴图强制参数**：
  - 全部 3D PBR 与接触阴影贴图开启 `mipmaps/generate=true`、`compress/mode=2`（VRAM 压缩）、`compress/high_quality=true`；
  - 法线贴图（`*_normal.png`）开启 `compress/normal_map=1`；
  - 粗糙度贴图（`*_roughness.png`）存在对应法线图时，必须启用 Godot 原生 Normal-to-Roughness Mipmap 联动（`roughness/mode=2` + `roughness/src_normal="res://assets/textures/<prefix>_normal.png"`）。
- **高频织物抗摩尔纹**：地面地毯等大面积高频表面**禁止**使用高对比度严格周期光栅纹理；片元 Shader（`shaders/level0_carpet.gdshader`）须结合视距、掠射角与 `dFdx/dFdy` 像素足迹施加柔和 Mip 偏置、平滑衰减法线并补偿微粗糙度，彻底杜绝行走时的摩尔纹闪烁。
