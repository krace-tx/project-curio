# Device · 人机交互外设与终端显示窗口适配域

> 承载物理输入外设、高分屏指针、窗口画布舞台与硬件触觉反馈抽象，仅单向依赖 `core/`，零具体业务 UI 控件与玩法快捷键耦合。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `display/` | [`BaseDisplaySystem`](display/base_display_system.gd) | 六层画布舞台托管、防越界窗口状态机、异形屏安全区逆矩阵投影与视口休眠控制 | [`_doc_display.md`](display/_doc_display.md) |
| `input/` | [`BaseInputSystem`](input/base_input_system.gd) | 键鼠手柄触控设备热切换追踪、上下文路由、改键冲突裁决与按键图标查询 | [`_doc_input.md`](input/_doc_input.md) |
| `cursor/` | [`BaseCursorSystem`](cursor/base_cursor_system.gd) | 硬件与软件双轨自定义光标驱动、设备感知自动显隐与点击反馈舞台 | [`_doc_cursor.md`](cursor/_doc_cursor.md) |
| `haptic/` | [`BaseHapticFeedback`](haptic/base_haptic_feedback.gd) | 跟随当前活跃输入设备的手柄双马达震动与移动端触觉脉冲反馈 | [`_doc_haptic.md`](haptic/_doc_haptic.md) |
