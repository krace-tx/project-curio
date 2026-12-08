---
name: spine-character-pipeline
description: >-
  2.5D Spine 角色拆件、连续网格蒙皮绑定与动作导出管线。在生成 2D/2.5D 骨骼角色、制作角色拆件图集、配置 Rev2D (*.r2d.json) 骨骼/IK/摆锤物理或导出 Spine 4.2 资产至 Godot 4 时触发。
---

# 2.5D Spine 角色生产管线

## 一、参考分册

| 工序阶段 | 必读分册 | 核心红线 |
| :--- | :--- | :--- |
| 角色比例、槽位与 `R14` 路径 | [references/arknights_25d_style_spec.md](references/arknights_25d_style_spec.md) | 2.8 头身斜 35° 视角；肢体严禁在肘膝踝处横切闭合黑线；内搭接区零描边 |
| 母图与 12 槽分件卡生图 | [references/ai_kit_generation_prompt_guide.md](references/ai_kit_generation_prompt_guide.md) | 必须以 `generate_mannequin_guide.py` 生成的品红底引导图作为垫图输入 |
| 骨骼、17 环网格与物理动作 | [references/rigging_mesh_and_motion_spec.md](references/rigging_mesh_and_motion_spec.md) | 17 环关节网格配 Hermite 双骨权重；禁用 `Math.sin` 匀速摆与 `RIFE` 光流补帧 |
| `operator_spec.json` 蓝图示例 | [examples/operator_blueprint_example.md](examples/operator_blueprint_example.md) | 声明式参数模板与常见畸变排查 |

## 二、执行步骤

源工程置于外部工作区 `<asset_workspace>/spines/<char_id>/`，不放入游戏仓库：

1. **生成人台与 12 槽引导垫图**：
   ```bash
   python3 .agents/skills/spine-character-pipeline/scripts/generate_mannequin_guide.py \
     --out-dir <asset_workspace>/spines/<char_id> [--master-ref <master_png>]
   ```
2. **垫图约束生图与目视初检**：传入 `kit_guide_front_34.png` 调用 `image-generator` 产出 `ai_sources/raw_kit_front_34.png`，用 `read_file` 确认脸型、刘海镂空、衣摆同款及一体未切断四肢。
3. **色键抠图、去内描边补帽与图集打包**：编写 `operator_spec.json` 后执行：
   ```bash
   python3 .agents/skills/spine-character-pipeline/scripts/slice_and_inpaint_caps.py \
     --spec <asset_workspace>/spines/<char_id>/operator_spec.json
   ```
4. **连续网格绑定、物理烘焙与 Spine 4.2 导出**：
   ```bash
   node .agents/skills/spine-character-pipeline/scripts/build_arknights_rig.mjs \
     --spec <asset_workspace>/spines/<char_id>/operator_spec.json
   ```
5. **五道门禁与视觉审计**：
   ```bash
   python3 .agents/skills/spine-character-pipeline/scripts/verify_spine_gate.py \
     --spec <asset_workspace>/spines/<char_id>/operator_spec.json
   ```
   确认终端输出 `[SPINE_GATE_PASS]`，调用 `read_file` 核验 `audit/audit_card_<char_id>.png` 无畸变；落入 `src/assets/` 后运行 `python3 .agents/skills/framework-aware/scripts/check_compliance.py`。
