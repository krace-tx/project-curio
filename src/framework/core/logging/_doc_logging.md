# Core · Logging 日志抽象契约与原始输出

> 承载与具体落盘通道完全解耦的日志分级定义、无状态降级打印与抽象门面契约。

- [`base_framework_logger.gd`](base_framework_logger.gd)：`BaseFrameworkLogger` 全局日志分级输出与环形缓冲导出的抽象门面契约。
- [`log_level.gd`](log_level.gd)：`LogLevel` 日志级别常量、输出标签与控制台高亮配色表。
- [`raw_log.gd`](raw_log.gd)：`RawLog` 启动早期与无日志服务实例时的无状态控制台降级打印工具。
