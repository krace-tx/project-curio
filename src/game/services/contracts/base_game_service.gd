@abstract
class_name BaseGameService
extends RefCounted

## 全局业务服务统一生命周期基类契约。
##
## 定位：归属 src/game/services/contracts，规范所有持有运行态状态或对接底层 I/O 的业务服务启动预热与逆序停机接口。
## 核心流程：由 game/composition 显式构造注入 -> 按拓扑顺序调用 initialize_async -> 进程退出时按逆序调用 shutdown_async 与 dispose。
## 依赖边界：仅依赖框架 Result 契约，严禁继承或持有场景树 Node 实例。


#region Service Identity & Lifecycle
## 返回本业务服务的唯一标识，用于装配诊断日志与停机追踪。
@abstract
func get_service_id() -> StringName


## 执行冷启期异步加载或本地存档预热，默认直接返回成功。
func initialize_async() -> Result:
	return Result.ok()


## 执行退出前异步脏数据刷盘或会话收尾，在底座 StorageSystem 停机前按逆序触发。
func shutdown_async() -> Result:
	dispose()
	return Result.ok()


## 同步释放内存缓存、回调句柄与底层依赖引用，供停机或离线单测重置使用。
func dispose() -> void:
	pass
#endregion
