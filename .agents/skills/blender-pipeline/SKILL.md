---
name: blender-pipeline
description: >-
  Blender 4.2~5.x 3D 角色、道具与场景资产生产管线。在编写 bpy/bmesh 脚本、操控 Blender MCP、规划 UV 与高低模烘焙、打包 ORM 贴图、制作 PBR/NPR 材质、绑定骨骼蒙皮或导出 GLB 至 Godot 4 时触发。
---

# Blender 3D 角色与资产生产管线

## 一、规范分册索引

| 工序子域 | 必读分册 | 核心红线 |
| :--- | :--- | :--- |
| 工程目录、集合与父子树 | [references/workspace_and_hierarchy_spec.md](references/workspace_and_hierarchy_spec.md) | `01_Export_Hierarchy / 02_Work_Helpers / 03_Studio_LookDev` 三层隔离；蒙皮网格直接父节点必须为 `ARM_*` |
| 角色素体、分件与蒙皮 | [references/character_modeling_and_rigging.md](references/character_modeling_and_rigging.md) | 45° A-Pose；形态键前先应用生成类修改器；被遮挡躯干挂 `Mask`；单顶点 `≤ 4` 骨骼权重归一化 |
| UV、烘焙、ORM 与材质 | [references/uv_baking_and_pbr_npr_textures.md](references/uv_baking_and_pbr_npr_textures.md) | 角色 `3~5` 材质槽、道具 `1~2` 槽；镜像 UV 次侧偏移 `U + 1.0`；程序节点必先烘焙为 `_albedo`、`_normalmap`、`_orm` |
| 道具、场地与硬表面 | [references/procedural_and_hardsurface_modeling.md](references/procedural_and_hardsurface_modeling.md) | 肢体采用 `bmesh` 连续环截面放样；硬表面保持非破坏性修改器栈 |
| Blender 4.2~5.x API | [references/api_reliability.md](references/api_reliability.md) | 禁用 5.0 已移除的 `action.fcurves`，改用 Slotted Actions；Blender `-Y` 对齐 Godot `+Z` |
| 出库体检与 Godot 落点 | [references/godot_export_contract.md](references/godot_export_contract.md) | DCC 源文件由外部工作区托管，只读产物落入 `src/assets/`；导出开启 `export_tangents=True` |
| 正反代码对照 | [examples/asset_patterns.md](examples/asset_patterns.md) | 蒙皮挂点、ORM 绑定、镜像 UV 与权重传递代码范式 |

## 二、执行通道与工具链

- **Headless CLI**：主力构建、Cycles 烘焙与体检，所有参数化构建沉淀为可重跑 `.py` 脚本。
- **Blender MCP**：GUI 已打开时先调 `blender_ping`，交互微调后的参数必须回写构建脚本。

1. **分件抽壳与素体遮挡剔除**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <char.blend> \
     --python .agents/skills/blender-pipeline/scripts/high_precision_refiner.py -- \
     --target MSH_Hero_Body --extract-vgroup Jacket_Zone --occlude-base --thickness 0.004 --save
   ```
2. **高低模烘焙与 ORM 打包**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <asset.blend> \
     --python .agents/skills/blender-pipeline/scripts/bake_and_pack_orm.py -- \
     --low MSH_Hero_Outfit [--high HIGH_Hero_Outfit] --tex-dir <04_textures_dir> \
     --prefix tex_<domain>_<subject>_outfit --size 2048 --bind-material --save
   ```
3. **三视图预览卡渲染与目视核验**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <asset.blend> \
     --python .agents/skills/blender-pipeline/scripts/render_lookdev_card.py -- \
     --out-dir <renders_dir> --name <stem>
   ```
   渲染后调用 `read_file` 检查 `<stem>_lookdev_card.png` 比例、剪影与材质高光。
4. **全链路门禁与导出**：
   ```bash
   python3 .agents/skills/blender-pipeline/scripts/run_pipeline_gate.py \
     [--build <build_script.py>] --blend <asset.blend> --glb <output.glb> --lookdev
   ```
   确认输出 `[BLENDER_GATE_PASS]` 后方可交付。
