# 通用重建命令、实机排查与变更验收清单

本文件汇总完整资产重建流水线、Windows PowerShell 执行说明、以及每次变更提交前的强制验收项。

---

## 1. 环境前提与 Shell 约定

- 目标环境已安装 **Godot 4.8+**（`godot`）、**Blender 5.x+**（`blender`）与 **Python 3**（含 `numpy`、`pillow`）并加入 `PATH`。
- **Windows PowerShell 5.1 提示**：不支持 `&&` / `||` 链接命令，批量串联请用 `;` 并检查 `$LASTEXITCODE`；若系统默认 `python` 缺少 `numpy`/`pillow`，请显式调用已安装依赖的 Python 可执行文件路径。

---

## 2. 标准全流程重建命令（在仓库根目录执行）

```powershell
# 1. 重新生成 2K 无缝 PBR 贴图、有机潮湿掩码与墙脚接触遮蔽贴图
python tools/generate_pbr_textures.py

# 2. 从代码重建 Blender 源工程并批量导出全部 33 个 .glb
blender --background --python tools/build_blender_kit.py

# 3. 若在 Blender 手动编辑了 source_assets/blender/level0_modular_kit.blend，仅批量重导出 .glb
blender --background source_assets/blender/level0_modular_kit.blend --python tools/export_blender_to_glb.py

# 4. Godot 无头首次导入 -> 对齐全部 .png/.glb 导入合规参数 -> 二次无头重导生效
godot --headless --import --path .
python tools/configure_imports.py
godot --headless --import --path .

# 5. 重建全部 32 个模块化预制件 + 装配无限主场景与 Room 0 归档场景
godot --headless --path . --script res://tools/build_modular_kit.gd
godot --headless --path . --script res://tools/assemble_level0_infinite.gd
godot --headless --path . --script res://tools/assemble_level0_room.gd

# 6. 无头双场景零报错启动自检
godot --headless --path . --quit-after 2
godot --headless --path . --quit-after 2 res://scenes/main/room0_archive.tscn

# 7. 启动实机交互漫游
godot --path .
```

> **提示**：如仅修改了脚本或 Shader，直接跳至第 6/7 步；如修改了灯具或模块预制件参数，仅需重跑 `build_modular_kit.gd`（如有调整环境参数再跑 `assemble_level0_infinite.gd`）。

---

## 3. 常见渲染/流式回归速查表

| 症状 | 首选排查点 |
| :--- | :--- |
| 抬头或转一圈阴影才出现 / 暗室突然变平亮 | 检查 `project.godot` 88 槽高精阴影图集配置（`8×2048 + 16×1024 + 64×512`）、视锥相交阴影灯数是否超上限、`level0_world.gd` 是否关闭了隐藏 `fy ± 1` 楼层灯光、以及 `distance_fade_shadow >= distance_fade_begin` |
| 移动视角到某些角度瞬间全屏黑屏 | 检查控制台是否先报 D3D12 `RESOURCES descriptor heap` 耗尽、再报 `set (1)` 未绑定。核对 `max_resource_descriptors=524288` 并重启游戏进程。若无此报错，检查自定义 Shader 中的 `pow(<=0, y)` 和 NaN |
| 低头俯看墙脚阴影消失、抬头才变黑 | 确认 OG 墙体/端头/转角/柱预制件均已挂接 `FloorContactAO`（`blend_mul + fog_disabled`），且 `SSAO` 未拉到过高值 |
| 远端灯盘亮白但下方走廊全黑 | 检查是否出现未错位的超长直通道（`_get_border_*_solid` 奇偶互斥）或 `AreaLight3D` `distance_fade_begin` 小于最大直线视距 |
| 深入迷宫后新墙体穿模 | 检查控制台 Jolt `max_bodies` 是否触发上限（须 `≥ 32768`）及 `ACTIVE_RADIUS_ADJ_FLOOR` 是否过大 |

### OG 开场镜头回归

`godot --headless --path . --fixed-fps 60 --script res://tests/level0_opening.gd`

在 4∶3 和 16∶9 视口中，将实际场景的两侧墙脚、隔断、插座和四盏灯投影到中央 640×480 画幅。各点与 OG 标记的距离须在 3 像素以内。另测静止取景、斜切墙端碰撞、轻点前进后停住、持续移动和折返时的视角变化。材质与明暗请用下方实机截图对照原图。

### Windows D3D12 黑屏回归

`godot --path . --resolution 640x360 --script res://tests/level0_streaming.gd`

用真实显卡连续跨越 96 个区块并旋转视角，逐帧检查 1,152 帧。出现引擎错误、空图像或整帧纯黑时返回 1。无 D3D12 设备或使用 `--headless` 时返回 2。此测试会直接移动相机，碰撞和步行体验仍需在漫游中检查。

### 性能与视觉 A/B 回归基准

```powershell
# 1080p / 2560x1600 稳态与 120 帧流式漫游性能基线（输出 FPS、CPU/GPU ms、P99、Draw Calls、节点/刚体数与显存）
godot --path . --resolution 1920x1080 --disable-vsync --script res://tests/level0_perf.gd
godot --path . --resolution 2560x1600 --disable-vsync --script res://tests/level0_perf.gd

# 可选：同时导出 4 个标准视角（OG 出生点、-45° 低头墙脚、程序化走廊、楼梯间）用于盲测 A/B 截图对比
godot --path . --resolution 1920x1080 --disable-vsync --script res://tests/level0_perf.gd -- --screenshots "<external_scratch_dir>"
```

---

## 4. 变更验收清单（提交前必查）

- [ ] `python tools/configure_imports.py` 输出 **0 项未合规导入**（全部 `.glb` 绑定 `glb_post_import.gd`、关闭建筑 LOD；全部 3D 贴图开启 Mipmap、BPTC 与正确的法线/粗糙度联动）。
- [ ] `godot --headless --path . --quit-after 2` 与 `res://scenes/main/room0_archive.tscn` 均零资源缺失、零脚本与着色器报错。
- [ ] 实机检查（RTX / Forward+）：
  - [ ] **隔断 T 型墙角、墙顶与跨楼层无任何漏光**，单色墙面无水平条带或斜向自阴影波纹；
  - [ ] **低头（`-45°`）、平视、抬头及原地 360° 旋转**：墙脚接触阴影与投射阴影均稳定无跳变；
  - [ ] **跨多区块与楼梯跨层漫游**：零黑屏、零 D3D12/Jolt 报错、远端无“亮灯黑走廊”、低掠射角行走地毯无摩尔纹闪烁。
- [ ] 工作区整洁：不提交 `.godot/`、`__pycache__/`、`*.blend1` / `*.blend2` 等临时产物；临时诊断脚本与截图放至外部 scratch 目录，不污染仓库。
