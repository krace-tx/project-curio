---
name: godot-scene-pipeline
description: >-
  Godot 4 场景装配与视觉验收管线。在创建、修改或重构 .tscn 场景、2D 响应式 UI、2D/3D 世界舞台或可复用预制体组件时触发，通过 Godot MCP 或原生 PackedScene 构建器序列化并执行渲染截图验收。
---

# Godot 4 场景构建与视觉验收管线

## 1. 参考分册

| 场景任务 | 必读分册 |
| :--- | :--- |
| Godot MCP 指令与 JSON Blueprint 构建 | [references/godot_mcp_workflow.md](references/godot_mcp_workflow.md) |
| 预制体拆分、`%UniqueName` 与路由契约 | [references/prefab_architecture_and_contracts.md](references/prefab_architecture_and_contracts.md) |
| 2D UI 响应式锚点、尺寸标志与排版 | [references/ui_layout_and_design_system.md](references/ui_layout_and_design_system.md) |
| 2D/3D 世界舞台、相机灯光与接地碰撞 | [references/world_stage_2d_3d.md](references/world_stage_2d_3d.md) |
| Blueprint 实战模板 | [examples/scene_blueprints.md](examples/scene_blueprints.md) |

## 2. `.tscn` 生成双通道

严禁手写或正则硬改含 `SubResource`、`ExtResource` 与深层节点的 `.tscn` 文本：

1. **Godot MCP 实时通道**：先运行 `python3 .agents/skills/godot-scene-pipeline/scripts/mcp_scene_cli.py status` 探活；在线时经 MCP 指令或 `mcp_scene_cli.py apply <blueprint.json>` 构建保存。
2. **离线构建通道**：编辑器未启动时执行 `python3 .agents/skills/godot-scene-pipeline/scripts/mcp_scene_cli.py apply <blueprint.json>`，自动回退 [scripts/headless_blueprint_builder.gd](scripts/headless_blueprint_builder.gd) 调用 `PackedScene.pack()` 落盘。

## 3. 执行步骤

1. **规格对齐**：基准分辨率 `1920x1080`，明确静态默认占位态、公开渲染方法与上行 `signal`。
2. **预制体拆解**：本地节点上限为叶组件 `≤ 15`、区域面板 `≤ 30`、顶层舞台 `≤ 25`，单文件硬上限 `40`；重复 `≥ 2` 次的结构必须拆分为独立子 `.tscn`。
3. **声明式装配**：自底向上保存子预制体后由父场景 `instantiate_scene` 挂载；严禁在 `_ready()` 中靠 `.new()` 堆砌静态容器骨架；子节点统一通过 `%UniqueName` 或 `@export` 寻址。
4. **结构树审计**：
   ```bash
   godot --headless --path . -s .agents/skills/godot-scene-pipeline/scripts/audit_scene.gd -- --dir=res://src/<target_view_dir>
   ```
5. **多分辨率渲染自检**：
   ```bash
   python3 .agents/skills/godot-scene-pipeline/scripts/capture_scene_preview.py --scene res://src/<target_scene>.tscn --out-dir <scratch_dir>/previews --resolutions 1920x1080,1280x720 --audit
   ```
   调用 `read_file` 核查截图无文字裁切、间距失衡、低分辨率挤压或 3D 浮空穿模。
6. **合规收口**：运行 `python3 .agents/skills/framework-aware/scripts/check_compliance.py` 确保全绿。
