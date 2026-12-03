@abstract
class_name BaseShaderSystem
extends Node

## 着色器分片预热与作用域生命周期管理门面契约。
##
## 业务代码与场景管线统一通过 [code]App.shader[/code] 访问本契约，核心职责：[br]
## - 作用域零 I/O 注册：按启动、模块与场景三级作用域登记预热清单，不提前加载重资源；[br]
## - 按需分帧预热：激活作用域时并发预载资产并分帧完成 GPU PSO 烘烤，支持并发请求合并；[br]
## - 引用计数租约回收：跨作用域共享同一着色器时按引用计数管理 [code]pin[/code] / [code]unpin[/code]；[br]
## - 画质变更增量补烤：仅对当前已激活作用域重新烘烤，绝不触碰未进入模块。

## 全局启动期公共常驻作用域标识
const SCOPE_BOOT: StringName = &"boot"


#region Scope ID Helpers
## 构造业务模块级着色器作用域标识。
static func module_scope_id(module_id: StringName) -> StringName:
	return StringName("module:%s" % String(module_id))


## 构造单场景级临时着色器作用域标识。
static func scene_scope_id(scene_path: String) -> StringName:
	return StringName("scene:%s" % scene_path)
#endregion


#region Registration APIs
## 注册或更新指定作用域的预热清单配置，仅记录元数据不触发磁盘 I/O。
@abstract
func register_scope(scope_id: StringName, config: ShaderWarmupConfig) -> Result


## 通过纯路径数组注册或更新指定作用域的预热清单。
@abstract
func register_paths(
	scope_id: StringName,
	paths: Array[String],
	frame_budget_ms: float = ShaderWarmupConfig.DEFAULT_FRAME_BUDGET_MS,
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


#region Warmup & Lease Lifecycle APIs
## 激活指定作用域并执行异步分帧预热，重复激活自动复用并递增租约计数。
@abstract
func acquire_scope(
	scope_id: StringName,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result


## 顺序激活一组作用域并归一化上报总进度，中途失败或取消时自动回滚本批次已获取租约。
@abstract
func acquire_scopes(
	scope_ids: Array[StringName],
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result


## 释放指定作用域一次租约；当计数归零时释放其独占资源的缓存钉住。
@abstract
func release_scope(scope_id: StringName) -> void


## 批量释放一组作用域的租约。
@abstract
func release_scopes(scope_ids: Array[StringName]) -> void


## 对临时路径集合执行一次性分帧预热，不登记持久化作用域且不常驻钉住缓存。
@abstract
func warmup_transient(
	paths: Array[String],
	frame_budget_ms: float = ShaderWarmupConfig.DEFAULT_FRAME_BUDGET_MS,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result


## 针对当前所有激活作用域触发增量 GPU PSO 补烤，用于画质或抗锯齿切换后重建管线。
@abstract
func rewarm_active_scopes(
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result
#endregion


#region Diagnostics
## 获取全部已注册作用域的运行期只读诊断快照列表。
@abstract
func get_scope_snapshots() -> Array[ShaderScopeSnapshot]


## 获取当前所有处于激活态的作用域标识列表。
@abstract
func get_active_scope_ids() -> Array[StringName]


## 查询指定资源路径当前被着色器系统持有的跨作用域 Pin 引用计数。
@abstract
func get_pin_ref_count(path: String) -> int
#endregion
