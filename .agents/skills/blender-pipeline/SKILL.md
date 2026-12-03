---
name: blender-pipeline
description: >-
  工业级 Blender 4.2～5.x 3D 角色、道具与模块化场景生产及贴图资产管理管线。在规划 3D 角色/道具/场地工程目录、编写或修改 Blender Python (bpy/bmesh) 脚本、操控 Blender MCP、制作高模重构/硬表面修改器栈、规划 UV 与材质槽收敛、执行高低模配对烘焙与 ORM 通道打包、制作 PBR 或二次元 NPR 材质、装配骨骼蒙皮与 NLA 动作，或导出 glTF/GLB 至 Godot 4 前自动触发。强制执行「Spec & Layout ➔ Model & UV ➔ Bake & ORM Pack ➔ Rig & NLA ➔ 10-Point Gate & LookDev ➔ Godot Deliver」六步闭环，严禁单文件大杂烩、材质槽爆炸、未烘焙程序节点直出或蒙皮层级违规。
---

# 工业级 Blender 3D 角色与资产生产管线 (`blender-pipeline`)

> 🎯 **核心使命**：将 3D 角色与场景生产从「单文件巨无霸、扁平对象汤、材质槽爆炸、程序节点导出丢失、衣服穿模」彻底升级为 **「外部素材平台分阶段工程解耦 + 解剖/换装模块化分件与 `Mask` 遮挡剔除 + 材质槽收敛与 ORM 单图双绑 + 4 骨骼权重上限 + 10 项确定性出库门禁」** 的工业级管线，同时支持 **专业 DCC 手工/SP 协作** 与 **`bpy` / Blender MCP 自动化生产**。

---

## 一、 四大技能协同边界

| 技能 | 核心职责边界 | 协同交接契约 |
| :--- | :--- | :--- |
| **`blender-pipeline`（本技能）** | 外部素材工作区分阶段 `.blend` 管理、角色素体/服饰/硬表面建模、UV 与高低模烘焙、ORM/NPR 贴图管理、骨骼绑定与纯净 `.glb` 导出 | 产出通过 `[BLENDER_GATE_PASS]` 的 `.glb` 与外置贴图 |
| **[`framework-aware`](../framework-aware/SKILL.md)** | `R01~R21` 架构与资产治理，`R14` `mdl_`/`skm_`/`tex_` 资产池目录命名字法与禁用词门禁 | 资产落入 `src/assets/common/` 或 `src/assets/<bundle>/` 时同步遵守 |
| **[`godot-scene-pipeline`](../godot-scene-pipeline/SKILL.md)** | 在 `.tscn` 世界舞台中装配 `.glb` 预制体、挂载 `BoneAttachment3D` 武器、布置 `WorldEnvironment` 与实机多分辨率帧验收 | `.glb` 通过出库体检后移交本管线装配舞台 |
| **[`spine-character-pipeline`](../spine-character-pipeline/SKILL.md)** | 2.5D 纸片骨骼小人（`SpineActor3D`）生产 | 3D 舞台掩体/地面由本技能供给，2.5D 纸片角色交由 Spine 管线 |

---

## 二、 双轨生产模式 × 双执行通道

1. **双轨资产工作流**：
   * **DCC 多阶段工程流**：按 `00_refs ➔ 01_highpoly ➔ 02_lowpoly_uv ➔ 03_bake_work ➔ 04_textures ➔ 05_rig` 拆分 `.blend` 与外置 `//` 相对路径贴图，主干保持无版本号固定文件名供 `Link / Library Override` 引用，历史版本归入 `_archive/`。
   * **AI + `bpy` 参数化流**：有机高模基底由 **MPFB2 标准四边面素体** 或 3D 扩散模型生成（**严禁用 Python 手写成千上万个有机顶点硬捏人体**），配合 `bpy.data` / `bmesh` 自动化执行重拓扑、分件抽壳折痕精加工、Cycles ORM 烘焙与骨骼装配。
2. **双执行通道**：
   * **通道 A · Headless CLI（主力确定性构建/烘焙/门禁）**：运行 `Blender --background --python <script.py>` 执行重拓扑、Cycles 烘焙、10 项体检与预览卡合成；参数化构建必须沉淀为可一键重跑的 `.py` 脚本。
   * **通道 B · Blender MCP（实时交互探针 `127.0.0.1:9876`）**：当用户已打开 Blender GUI 时，先调 `blender_ping` 探活，通过 MCP 实时微调与截图检视（每步自动记录 `Undo`），确认的参数必须回写固化至构建脚本。

---

## 三、 渐进式披露知识库路由（执行前按需 `read_file` 注入）

严禁凭直觉盲写 `bpy` 代码或堆砌材质球，进入具体工序前**必须点对点查阅**对应分册：

| 任务阶段 / 技术子域 | 必读规范分册 | 核心防坑红线 |
| :--- | :--- | :--- |
| **工程目录拆分、集合隔离与父子场景树** | [`references/workspace_and_hierarchy_spec.md`](./references/workspace_and_hierarchy_spec.md) | 强制 `01_Export_Hierarchy` / `02_Work_Helpers` / `03_Studio_LookDev` 三层隔离；**蒙皮网格直接 `parent` 必须是 `ARM_*`（严禁夹 `Empty`）**；静态可动件走 `PIVOT_*`。 |
| **3D 人物素体、服饰分件、防穿模与蒙皮动作** | [`references/character_modeling_and_rigging.md`](./references/character_modeling_and_rigging.md) | 采用 **45° A-Pose**；头部独立拆分管理 `Shape Keys`（制作形态键前必先塌陷生成类修改器）；被遮挡躯干挂 `Mask` 剔除；衣服通过 `Data Transfer` 继承素体权重并锁死 **单顶点 ≤ 4 骨骼 + 归一化**；刚性挂件走 `SOCKET_*`。 |
| **UV 规划、高低模烘焙、ORM 打包与 PBR/NPR** | [`references/uv_baking_and_pbr_npr_textures.md`](./references/uv_baking_and_pbr_npr_textures.md) | **多物理质感 ≠ 多材质球**（角色收敛至 3～5 槽，道具 1～2 槽）；镜像 UV 烘焙前次侧偏移 **`U + 1.0`**；程序节点必先烘焙为 `_albedo`(`sRGB`) + `_normalmap`(`Non-Color`, OpenGL `+Y`) + `_orm`(`Non-Color`, R:AO/G:Rough/B:Metal)；NPR 角色执行面部法线球传递。 |
| **道具与模块化场地、硬表面修改器栈与放样** | [`references/procedural_and_hardsurface_modeling.md`](./references/procedural_and_hardsurface_modeling.md) | 先立 `00_refs` 设定与 `70/20/10` 三级体块；管线肢体用 `bmesh` 连续环截面放样（严禁 8 点 Cube 直挂 Subsurf 缩水）；硬表面保持非破坏性修改器栈。 |
| **Blender 4.2～5.x API 兼容与跨引擎坐标** | [`references/api_reliability.md`](./references/api_reliability.md) | 优先 `bpy.data`/`bmesh`；判 `if mat.node_tree is None:` 规避 5.2 `use_nodes` 废弃警告；**严禁访问 5.0 已移除的 `action.fcurves`**（改用 Slotted Actions）；Blender `-Y` 对应 Godot `+Z`。 |
| **出库七项体检、`R14` 落点与 Godot 4 挂载** | [`references/godot_export_contract.md`](./references/godot_export_contract.md) | DCC 源工程由独立素材管理平台托管，产物落入 `src/assets/<bundle>/models/<mdl\|skm>_<bundle>_<subject>.glb` 或 `src/assets/common/models/`；导出必开 `export_tangents=True`。 |
| **常见报错排查与 6 大正反代码对照** | [`examples/asset_patterns.md`](./examples/asset_patterns.md) | 查阅蒙皮挂点、ORM 单图双绑、镜像 UV 偏移、权重传递与 Blender 5.x 动画正反范式。 |

---

## 四、 强制执行六步确定性闭环与工具链命令

```text
[1. Spec & Layout] ➔ [2. Model & UV] ➔ [3. Bake & ORM Pack] ➔ [4. Rig & NLA] ➔ [5. 10-Point Gate & LookDev] ➔ [6. Godot Deliver]
                                                                    ▲                             │
                                                                    └── 色彩空间/权重/穿模/简陋 立即返工 ──┘
```

1. **分件抽壳、边界折痕硬化与素体遮挡剔除（`high_precision_refiner.py`）**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <char.blend> \
     --python .agents/skills/blender-pipeline/scripts/high_precision_refiner.py -- \
     --target MSH_Hero_Body --extract-vgroup Jacket_Zone --occlude-base --thickness 0.004 --save
   ```
2. **高低模/程序化节点自动烘焙与 ORM 三通道打包（`bake_and_pack_orm.py`）**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <asset.blend> \
     --python .agents/skills/blender-pipeline/scripts/bake_and_pack_orm.py -- \
     --low MSH_Hero_Outfit [--high HIGH_Hero_Outfit] --tex-dir <04_textures_dir> \
     --prefix tex_<domain>_<subject>_outfit --size 2048 --bind-material --save
   ```
3. **摄影棚三合一 LookDev 预览卡渲染与目视比对（`render_lookdev_card.py`）**：
   ```bash
   /Applications/Blender.app/Contents/MacOS/Blender --background <asset.blend> \
     --python .agents/skills/blender-pipeline/scripts/render_lookdev_card.py -- \
     --out-dir <renders_dir> --name <stem>
   ```
   > 渲染后**必须调用 `read_file` 亲自审阅 `<stem>_lookdev_card.png`**（正视 + 侧视 + 45° 轴测），对照概念图核查比例、剪影、贴合度与高光质感。
4. **跨平台一键全链路门禁：构建 ➔ 10 项结构与贴图断言 ➔ Godot 导入与 `R14` 校验（`run_pipeline_gate.py`）**：
   ```bash
   python .agents/skills/blender-pipeline/scripts/run_pipeline_gate.py \
     [--build <build_script.py>] --blend <asset.blend> --glb <output.glb> --lookdev
   ```
   > 必须确保终端输出 **`[BLENDER_GATE_PASS]`**（及全链路 **`[PIPELINE_GATE_ALL_GREEN]`**），零未修复 Error 方可交付。

---

## 五、 回复声明格式契约

凡触发本技能执行 3D 资产构建、改造、烘焙或质检，回复开头必须包含以下状态声明：

```markdown
> 🛠️ **已加载 Skill**：`blender-pipeline`
> 📖 **已注入规范**：`workspace_and_hierarchy_spec.md`、`character_modeling_and_rigging.md`、`uv_baking_and_pbr_npr_textures.md`
> ✅ **已通过门禁**：`verify_blender_asset.py` (`[BLENDER_GATE_PASS]`) + `<stem>_lookdev_card.png` 视觉验收通过
```
