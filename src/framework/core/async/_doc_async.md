# Core · Async 异步守卫与冷却调度

> 统一封装可取消协程作用域、并发取消令牌与单定时器冷却防抖状态机。

- [`task_scope.gd`](task_scope.gd)：`TaskScope` 绑定宿主节点实例 ID，在节点离树或销毁时自动取消悬挂协程，提供 `sleep`、`gather`、`race` 与静态守卫 `wait`。
- [`cancellation_token.gd`](cancellation_token.gd)：`CancellationToken` 轻量协作式取消令牌，透传至网络、资源加载与异步流水线。
- [`cooldown_scheduler.gd`](cooldown_scheduler.gd)：`CooldownScheduler` 基于 `IDLE -> EXECUTING -> COOLDOWN` 三态机与单定时器不变量，实现高频限流、尾部合并补发与并发串行互斥。
