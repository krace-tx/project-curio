# Framework · Input

> 键鼠与手柄双轨键位映射、上下文作用域栈与交互式改键系统，公开契约为 [`BaseInputSystem`](base_input_system.gd)，通过 `App.input` 访问。

```text
src/framework/device/input/
|-- _doc_input.md
|-- base_input_system.gd
|-- types/
|   |-- input_device_type.gd
|   |-- input_context_type.gd
|   |-- input_chord.gd
|   `-- input_glyph_info.gd
`-- internal/
    |-- input_system.gd
    |-- input_device_tracker.gd
    |-- input_rebind_capturer.gd
    `-- input_map_adapter.gd
```

## 核心设计机制

1. **零业务硬编码快照与双轨隔离**：[`InputMapAdapter`](internal/input_map_adapter.gd) 启动时自动快照 `project.godot` 中声明的非 `ui_*` 动作，业务层亦可通过 `register_action` 动态注册；每个动作独立维护键鼠主副与手柄主副四个 [`InputChord`](types/input_chord.gd) 槽位。
2. **复合键高阶优先消费与连续轴豁免**：组合键触发后持续抑制同作用域低阶单键直至松开，`get_vector` 自动豁免修饰键锁。
3. **上下文栈与防关弹窗穿透**：从 `UI` 上下文退回 `GAMEPLAY` 时自动对未松开按键启用松开解锁保护，并在玩法与录制态自动抑制桌面系统输入法候选框。
4. **内聚槽位与冲突策略**：`BaseInputSystem` 直接提供 `Slot`、`ConflictPolicy` 枚举与 `ERR_*` 错误码常量，仅导出与出厂快照不同的增量补丁字典。
