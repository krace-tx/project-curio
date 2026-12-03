# 碧海苑·东厢房与湖畔庭院（竖切片 Demo）

- **场景**：`scn_bihai_east_demo` / `碧海苑·东厢房与湖畔庭院`
- **资产分包**：`src/assets/ch01_yanshi/`（独立 `pack.json`）+ `src/assets/common/`（通用 Shader）
- **规范与基准**：[`style_spec.md`](../../style_spec.md) · [`tech_spec.md`](../../tech_spec.md) · [`03_scene_workflow_template.md`](../../../../design/art/03_scene_workflow_template.md) · [`内景基准`](../../refs/ref_scene_east_room.png) · [`外景基准`](../../refs/ref_scene_bihai_courtyard.png)

---

## 阶段一 · 需求与规划

- **01 分析需求**：
  - **流线**：室外湖畔青石台 ➔ 石阶游廊 ➔ 东厢房室内（第三人称自由走动，净高 `>= 3.6m`，门洞 `1.6×2.4m` 防镜头顶棚与卡门）。
  - **交互点**：方桌（残烛/火折子/漆木匣）、铜镜妆台（朱红流苏）、临湖雕花窗扇（开关/锁扣）、拔步床（纱幔）、右侧记忆虚影角（柜/瓶/凳）。
- **02 确认需求**：
  - Demo 首版验证 **2 态光照**：主态「子夜冷月 + 残烛」与对照态「日间清透」；第三夜赤月与破窗火墙作为二期状态叠加。
  - 待补参数：交互高亮触发半径（暂定 `2.0m`）与具体交互台词占位。
- **03 评估任务**：
  - **尺度与复用**：扩建后可走动区约 `24m × 20m`（约 `320 m²` O 型碧海苑大院：含 `12×15m` 中庭青石广场与石桌弈棋区、`8×4m` 北临湖观景台、西厢房外廊与 `7.0×10.0m` 东厢房内室）；建筑套件复用率预估 `>= 75%`（直接复用于西厢、听雨轩、栖梧居、书房）。
  - **渲染难点**：室内外冷暖光源衔接、窗棂透光与右侧记忆黑雾虚影的半透明开销控制。
- **04 拆解任务**：白模走查 ➔ 古建 B-Tier 模块（7 件）➔ 室内家具/交互道具（5 件）➔ 远景 2D 湖山卡片（1 套）➔ Godot 装配与双态灯光联调。
- **05 任务排序**：`P0` 白模通路与机位堵死 ➔ `P1` 古建套件与雕花窗/拔步床 Hero ➔ `P2` 方桌道具、冬梅与远景卡片 ➔ `P3` 装配、Shader 与双态光照验收。

---

## 阶段二 · 概念与清单

- **06 概念与思路**：外景以「冷蓝湖面 + 哑光青石板 + 透窗烛火/两盏檐灯」定调；入室后以「窗棂冷月斜切 + 方桌暖烛焦点 + 右角黑雾重影」形成前/中/远三层电影纵深。
- **07 列举清单（`R14` 资产落盘契约）**：

| 编号 | 资产 | 尺寸 | 分级 | 交付文件（`src/assets/ch01_yanshi/`） |
| :--- | :--- | :--- | :---: | :--- |
| `ENV-001` | 灰墙木柱墙体模块 | `4.0×4.0m` | `B-Tier` | `models/mdl_yanshi_wall_bay.glb` |
| `ENV-002` | 梁架与坡屋檐模块 | `4.0×3.6m` | `B-Tier` | `models/mdl_yanshi_roof_eave.glb` |
| `ENV-003` | 游廊木栏与石台基 | `4.0×2.6m` | `B-Tier` | `models/mdl_yanshi_veranda_base.glb` |
| `ENV-004` | 临湖雕花窗扇（可开关） | `2.8×2.6m` | `Hero` | `models/mdl_yanshi_lattice_window.glb` |
| `ENV-005` | 门扇与通行门框 | `1.8×2.58m` | `B-Tier` | `models/mdl_yanshi_door_frame.glb` |
| `ENV-006` | 哑光青石地面与石栏 | `4.0×4.0m` | `B-Tier` | `models/mdl_yanshi_bluestone_deck.glb` |
| `ENV-007` | 冬梅枯枝与疏竹组 | `3.4×2.6m` | `B-Tier` | `models/mdl_yanshi_winter_plum.glb` |
| `PRP-001` | 素纱拔步床（含纱幔） | `2.4×2.2m` | `Hero` | `models/mdl_yanshi_canopy_bed.glb` |
| `PRP-002` | 八仙方桌（残烛/火折/木匣） | `1.2×1.2m` | `Hero` | `models/mdl_yanshi_table_clues.glb` |
| `PRP-003` | 铜镜妆台（含朱红流苏） | `1.2×1.48m` | `C-Tier` | `models/mdl_yanshi_dressing_table.glb` |
| `PRP-004` | 记忆虚影角（柜/青花瓶/矮凳） | `1.8×1.9m` | `C-Tier` | `models/mdl_yanshi_memory_corner.glb` |
| `PRP-005` | 檐下纸灯笼（含红穗） | `0.31×0.72m` | `C-Tier` | `models/mdl_yanshi_eave_lantern.glb` |
| `BG-001` | 远景水彩湖山亭台卡片 | `2D Layer` | `2D` | `textures/tex_yanshi_lake_sky_card.png` |

- [x] **08 平面空间概念**：见 1:1 米制网格蓝图 [`ref_plan_bihai_east_demo.png`](../../refs/ref_plan_bihai_east_demo.png)（1 格 = `1.0m`，`16m × 14m` 总图幅）。
  - **空间分区**：西北 `BG-001` 碧海湖水景 ➔ 室外青石平台（`4.4×10.8m`）➔ 抬高游廊（`+0.45m`、宽 `2.4m`）➔ 东厢房双跨内室（`8.0×6.0m`、`>=3.6m` 净高）。
  - **动线净宽**：室外主通路 `>=2.8m` ➔ 登廊石阶 `2.4m` ➔ 游廊净宽 `2.0m` ➔ 双开木门 `1.6×2.4m` ➔ 室内走道 `>=1.6m`、桌床绕行 `>=1.2m`。
  - **第三人称防遮挡**：临湖石栏 `H<=0.85m` 露出湖山远景；檐灯挂高 `>=2.65m`；门洞两侧留 `1.2m` 无摆件缓冲；`CAM-1` 与 `CAM-2` 贯通主锚点零盲区。
- [x] **09 物品概念设计**：锁定两项 Hero 资产材质分区、可动枢纽与 `2.0m` 高亮位（建模按 `07/08` 严格米制尺寸执行）：
  - `ENV-004` 临湖雕花窗扇 [`ref_prop_env004_lattice_window.png`](../../refs/ref_prop_env004_lattice_window.png)：材质分区（暗木框 `Rough=0.72` / 透光桑皮纸 `Subsurface/Emission` / 氧化铜锁扣 `Metal=0.85`）；双中扇设 `PIVOT_Leaf_L/R` 可开合，`2.0m` 交互高亮位锚定中央铜锁扣。
  - `PRP-002` 八仙方桌与道具组 [`ref_prop_prp002_table_clues.png`](../../refs/ref_prop_prp002_table_clues.png)：材质分区（暗木桌面 / 黄铜烛台与白蜡 / 旧竹筒火折子 / 黑红漆木匣 `Rough=0.35`）；木匣盖设 `PIVOT_Lid` 可掀缝露蜿蜒空凹槽，`2.0m` 交互高亮位锚定桌面三件套。

---

## 阶段三 · 白模与制作

- [x] **10 搭建白模**：已通过 `godot-scene-pipeline` 原生装配扩建版 [`bihai_east_whitebox.tscn`](../../../../../src/test/yanshi_whitebox/bihai_east_whitebox.tscn)（`24m × 20m` 碧海苑大院：含中庭弈棋区、北临湖观景台、西厢外廊、`7×10m` 东厢房、箱庭围合 `wb_diorama_boundary.tscn` 与 `1.70m` 人台共 5 个模块化子预制体；通过 `audit_scene.gd` 零报错验收与 `CAM-1/CAM-2` 实机帧检查；F6 支持 `WASD` 走查、`1/2/3/4` 切机位、`L` 切双态光）。
- [x] **11 制作物品**：`13/13` 件场景运行时资产已全部完成高/低模、UV、水彩手绘贴图（Albedo/Normal/ORM/Emission）、Blender 10 项出库审计（`--strict` 零警告）、LookDev 三视图复核与 Godot 4 `R14` 入库验证（分包清单 [`pack.json`](../../../../../src/assets/ch01_yanshi/pack.json)）：
  - **批次 1（Hero）**：[`mdl_yanshi_lattice_window.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_lattice_window.glb)（`ENV-004`：`2.8×2.6m`，`5,288 tris`，`2 mats`，含 `PIVOT_Leaf_L/R` 与铜锁扣）、[`mdl_yanshi_table_clues.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_table_clues.glb)（`PRP-002`：`1.2×1.2×0.82m`，`4,740 tris`，`2 mats`，含残烛/火折子/掀盖漆木匣与 `PIVOT_Lid` 蛇形空匕首凹槽）。
  - **批次 2（B-Tier 古建套件 + 拔步床）**：[`mdl_yanshi_wall_bay.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_wall_bay.glb)（`392 tris`）、[`mdl_yanshi_roof_eave.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_roof_eave.glb)（`1,056 tris`）、[`mdl_yanshi_veranda_base.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_veranda_base.glb)（`716 tris`）、[`mdl_yanshi_door_frame.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_door_frame.glb)（`1,304 tris`，净通 `1.6×2.4m`，含 `PIVOT_Door_L/R`）、[`mdl_yanshi_bluestone_deck.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_bluestone_deck.glb)（`992 tris`）、[`mdl_yanshi_winter_plum.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_winter_plum.glb)（`866 tris`）与 Hero [`mdl_yanshi_canopy_bed.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_canopy_bed.glb)（`2.4×2.2×2.2m`，`1,544 tris`，束腰素纱帷幔）。
  - **批次 3（C-Tier 道具 + 远景水彩卡）**：[`mdl_yanshi_dressing_table.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_dressing_table.glb)（`PRP-003`：`340 tris`，`1 mat`，铜镜朱红流苏）、[`mdl_yanshi_memory_corner.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_memory_corner.glb)（`PRP-004`：`300 tris`，`1 mat`，大柜/青花梅瓶/矮凳）、[`mdl_yanshi_eave_lantern.glb`](../../../../../src/assets/ch01_yanshi/models/mdl_yanshi_eave_lantern.glb)（`PRP-005`：`264 tris`，`1 mat`，含 `SOCKET_Hang` 挂点与暖光自发光灯罩）与 `BG-001` 远景卡片 [`tex_yanshi_lake_sky_card.png`](../../../../../src/assets/ch01_yanshi/textures/tex_yanshi_lake_sky_card.png)（`2048×1024` 丹治匠子夜湖山听雨轩水彩背景）。

---

## 阶段四 · 装配与验收

- [x] **12 场景装配**：已通过 `godot-scene-pipeline` 原生组装全美实景舞台 [`bihai_east_demo.tscn`](../../../../../src/test/yanshi_demo/bihai_east_demo.tscn)（含外庭湖畔、东厢房建筑壳体、室内家具道具组与箱庭围合+`BG-001` 远景卡片共 5 个模块化 `.tscn` 预制体），全部 `13/13` 件资产稳固接地并补齐墙体/家具碰撞与 `2.0m` `Area3D` 交互触发区（支持 `F` 键驱动门窗 `PIVOT_*` 开关动画与线索查验提示）；通过 `audit_scene.gd`（5/5 `PASS`）及 `CAM-1/CAM-2 × 子夜/日间` `1920×1080` 实机帧视觉验收。
- [ ] **13 灯光叙事**：部署「子夜冷月残烛 / 日间清透」双态光照、环境雾、远景卡片与记忆黑雾 Shader。
- [ ] **14 交互测试**：联调 `2.0m` 边缘高亮反馈、窗扇开关与 PC/Mobile 双端帧率预算。
- [ ] **15 验收**：通过自动化资产检查（`R14`）与实机双端验收归档。
