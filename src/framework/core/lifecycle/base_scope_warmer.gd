@abstract
class_name BaseScopeWarmer
extends Node

## 作用域预热与引用计数租约托管抽象契约。[br]
##
## 定位：归属 core/lifecycle 生命周期底座，向场景路由等上层容器暴露与具体渲染管线解耦的作用域租约接口。[br]
## 核心流程：按启动、模块或场景维度登记路径 -> 异步分帧激活作用域并递增租约 -> 退栈时释放租约或注销临时作用域。[br]
## 依赖边界：仅依赖 Result、CancellationToken 与引擎 Node，零渲染器或媒体实现耦合。

## 全局启动期公共常驻作用域标识
const SCOPE_BOOT: StringName = &"boot"
## 默认单帧最大预热耗时预算，单位毫秒
const DEFAULT_FRAME_BUDGET_MS: float = 6.0


#region Scope ID Builders
## 构造业务模块级作用域唯一标识。
static func module_scope_id(module_id: StringName) -> StringName:
	return StringName("module:%s" % String(module_id))


## 构造单场景级临时作用域唯一标识。
static func scene_scope_id(scene_path: String) -> StringName:
	return StringName("scene:%s" % scene_path)
#endregion


#region Registration Contracts
## 通过路径数组注册或更新指定作用域的预热清单。
@abstract
func register_paths(
	scope_id: StringName,
	paths: Array[String],
	frame_budget_ms: float = DEFAULT_FRAME_BUDGET_MS,
	pin_in_asset_cache: bool = true
) -> Result


## 注销指定作用域定义并释放其当前持有的全部缓存租约。
@abstract
func unregister_scope(scope_id: StringName) -> void


## 查询指定作用域是否已注册。
@abstract
func has_scope(scope_id: StringName) -> bool


## 查询指定作用域当前是否处于激活持有态。
@abstract
func is_scope_active(scope_id: StringName) -> bool
#endregion


#region Lease Lifecycle Contracts
## 激活单个作用域并执行异步分帧预热，重复激活自动复用并递增租约计数。
@abstract
func acquire_scope(
	scope_id: StringName,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result


## 顺序激活一组作用域并归一化上报进度，中途失败或取消时自动回滚已获取租约。
@abstract
func acquire_scopes(
	scope_ids: Array[StringName],
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result


## 释放单个作用域的一次租约，计数归零时解除独占缓存钉住。
@abstract
func release_scope(scope_id: StringName) -> void


## 批量释放一组作用域的租约。
@abstract
func release_scopes(scope_ids: Array[StringName]) -> void
#endregion
