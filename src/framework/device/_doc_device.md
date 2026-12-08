# Device · 人机交互外设与终端显示窗口适配域

> 承载物理输入外设、高分屏指针、窗口画布舞台与硬件触觉反馈抽象，仅单向依赖 `core/`，零具体业务控件、玩法快捷键与视觉粒子耦合。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `display/` | [`DisplaySystem`](display/display_system.gd) | 六层画布舞台托管、防越界窗口状态机、异形屏安全区逆矩阵投影与视口休眠控制 | [`_doc_display.md`](display/_doc_display.md) |
| `input/` | [`BaseInputSystem`](input/base_input_system.gd) | 键鼠手柄设备热切换追踪、上下文栈路由、双轨改键冲突裁决与按键图标查询 | [`_doc_input.md`](input/_doc_input.md) |
| `cursor/` | [`CursorSystem`](cursor/cursor_system.gd) | 五层交互优先级光标裁决、高分屏软硬件指针切换、手柄自动显隐与窗口锁边自愈 | [`_doc_cursor.md`](cursor/_doc_cursor.md) |
| `haptic/` | [`HapticFeedback`](haptic/haptic_feedback.gd) | 跟随当前活跃输入设备的手柄高低频双马达震动、移动脉冲与视觉微震信号 | [`_doc_haptic.md`](haptic/_doc_haptic.md) |
