# Core · Async 异步取消与冷却节流调度

> 统一封装无宿主耦合的协作式异步取消令牌与单定时器冷却防抖状态机；节点绑定的生命周期作用域归属 [`lifecycle/`](../lifecycle/_doc_lifecycle.md)。

- [`cancellation_token.gd`](cancellation_token.gd)：`CancellationToken` 轻量协作式取消令牌，透传至网络、资源加载与异步流水线。
- [`cooldown_scheduler.gd`](cooldown_scheduler.gd)：`CooldownScheduler` 基于 `IDLE -> EXECUTING -> COOLDOWN` 三态机与单定时器不变量，实现高频限流、尾部合并补发与并发串行互斥。
