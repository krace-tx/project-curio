# Core · Result 错误值与结果单子

> 承载框架统一的错误值返回契约与不可变错误对象，零外部与上层依赖。

- [`result.gd`](result.gd)：`Result` 可失败操作统一返回单子，强制调用方显式分流成功负载与失败错误。
- [`framework_error.gd`](framework_error.gd)：`FrameworkError` 不可变结构化错误实体，统一承载 `Module.Reason` 错误码、分类、可重试标记与诊断上下文。
