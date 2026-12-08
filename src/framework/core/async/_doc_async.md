# Core · Async 异步协作取消原语

> 统一封装无宿主节点耦合的协作式异步取消令牌；节点绑定的生命周期任务作用域归属 [`lifecycle/`](../lifecycle/_doc_lifecycle.md)。

- [`cancellation_token.gd`](cancellation_token.gd)：`CancellationToken` 轻量协作式取消令牌，透传至网络、资源加载、着色器预热与异步流水线。
