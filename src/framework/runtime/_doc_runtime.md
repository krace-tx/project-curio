# Runtime · 框架唯一组合根与生命周期层

> 归属 L2 顶层装配层，居于 `core`、`platform`、`content`、`media`、`device`、`systems` 六大领域之上，是唯一允许实例化并注入各子系统私有实现的组合根。

## 核心成员

- [`framework_runtime.gd`](framework_runtime.gd)：`FrameworkRuntime` 按拓扑顺序构造注入、初始化、启动回滚与逆序停机全部 17 大常驻服务，并完成 `AuthSystem` 与 `ClockSystem` 等跨分域回调桥接。
- [`native_ext_guard.gd`](native_ext_guard.gd)：`NativeExtGuard` 提供官方 `godot-cpp` 扩展运行态探针与 `manifest.sha256` 动态库完整性校验。
- [`autoload/_doc_autoload.md`](autoload/_doc_autoload.md)：全局 Autoload 单例 `App` 服务定位器与 `EventBus` 事件总线。
- `types/`：[`runtime_state.gd`](types/runtime_state.gd) 运行时生命周期状态枚举。
- `internal/`：[`runtime_manifest.gd`](internal/runtime_manifest.gd) 拓扑清单、[`runtime_service_host.gd`](internal/runtime_service_host.gd) 依赖校验与宿主管理、[`app_lifecycle_arbiter.gd`](internal/app_lifecycle_arbiter.gd) 前后台失焦三级裁决器。
