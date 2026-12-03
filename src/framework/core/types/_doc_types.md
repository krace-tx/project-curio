# Core · Types 底层契约与值域原语

> 零外部依赖的跨框架公共契约与值域原语集合，供 `core/`、`servers/`、`runtime/` 与上层业务统一引用。

- [`result.gd`](result.gd)：`Result` 不可变操作结果容器，统一表达成功载荷与失败错误码。
- [`framework_error.gd`](framework_error.gd)：`FrameworkError` 结构化错误对象，包含错误码、原因描述与可重试标记。
- [`log_level.gd`](log_level.gd)：`LogLevel` 全局日志分级枚举。
- [`raw_log.gd`](raw_log.gd)：`RawLog` 启动前或纯底层的无依赖日志输出通道。
- [`focus_pause_policy.gd`](focus_pause_policy.gd)：`FocusPausePolicy` 前后台焦点失焦三级策略枚举与纯裁决真值表，同时供 [`BaseScene`](../../servers/scene/base_scene.gd) 与 [`AppLifecycleArbiter`](../../runtime/internal/app_lifecycle_arbiter.gd) 消费。
- [`uuid.gd`](uuid.gd)：`Uuid` 生成 RFC 4122 UUID v4 并支持 22 字符 base64url 短码无损互转。
- [`version.gd`](version.gd)：`Version` 读取客户端版本号并执行点分数字版本三路比较。
- [`time_format.gd`](time_format.gd)：`TimeFormat` 提供墙钟时间字符串与 `MM:SS` / `HH:MM:SS` 时长文本格式化。
