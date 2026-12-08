# Core · Lifecycle 生命周期、节点挂载与失焦策略

> 统一托管节点树进出安全、宿主绑定协程作用域与窗口失焦挂起裁决。

- [`task_scope.gd`](task_scope.gd)：`TaskScope` 绑定宿主节点生命周期，退树或销毁时自动取消悬挂协程与延时等待。
- [`node_tree.gd`](node_tree.gd)：`NodeTree` 场景树节点挂载、预制体实例化、克隆、安全销毁与信号驱动就绪等待门面。
- [`focus_pause_policy.gd`](focus_pause_policy.gd)：`FocusPausePolicy` 系统挂起、玩法策略与用户偏好三级失焦暂停纯函数裁决器。
