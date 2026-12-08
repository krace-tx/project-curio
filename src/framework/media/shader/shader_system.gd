class_name ShaderSystem
extends Node

## 着色器作用域生命周期管理、并发合并加载与分帧 GPU 管线预热公开门面服务。
##
## 定位：归属 framework/media/shader，统一管理启动、模块与场景三级着色器预热作用域与跨作用域引用计数钉住租约。
## 核心流程：register_scope 零 I/O 登记配置 -> acquire_scope 并发合并预载资产并委托 ShaderWarmer 分帧烘烤 -> release_scope 归零解钉。
## 依赖边界：仅依赖 ShaderScopeRegistry、ShaderWarmer、ShaderWarmupConfig、ShaderWarmupReport、BaseAssetSystem、BaseFrameworkLogger、CancellationToken 与 Result。

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"shader"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = [&"asset"]
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"logger"]
#endregion

#region Scope Constants & Helpers
## 全局启动期公共常驻作用域标识。
const SCOPE_BOOT: StringName = &"boot"


## 构造业务模块级着色器作用域标识。
static func module_scope_id(module_id: StringName) -> StringName:
	return StringName("module:%s" % String(module_id))


## 构造单场景级临时着色器作用域标识。
static func scene_scope_id(scene_path: String) -> StringName:
	return StringName("scene:%s" % scene_path)
#endregion


#region 错误码与内部类型
const ERR_SCOPE_NOT_FOUND: String = "Shader.ScopeNotFound"
const ERR_CANCELLED: String = "Shader.Cancelled"
const _LOG_TAG: String = "Shader"

class _InflightWarmup extends RefCounted:
	signal finished(result: Result)
	var done: bool = false
	var result: Result = null

	## 完结当前进行中的预热批次，固化结果并唤醒全部并发等待者。
	func complete(res: Result) -> void:
		if done:
			return
		done = true
		result = res
		finished.emit(res)
#endregion


#region 私有状态
var _asset_system: BaseAssetSystem = null
var _logger: BaseFrameworkLogger = null
var _registry: ShaderScopeRegistry = ShaderScopeRegistry.new()
var _inflight: Dictionary = {} ## StringName -> _InflightWarmup
#endregion


#region 生命周期
## 注入资产系统与框架日志依赖。
func _init(asset_system: BaseAssetSystem = null, logger: BaseFrameworkLogger = null) -> void:
	_asset_system = asset_system
	_logger = logger


## 执行框架模块初始化阶段钩子。
func initialize() -> Result:
	return Result.ok()


## 释放全部作用域缓存钉住，并以取消错误唤醒所有尚未结束的并发预热协程。
func dispose() -> void:
	var unpin_paths: Array[String] = _registry.clear_all()
	_unpin_paths(unpin_paths)
	for key: Variant in _inflight.keys():
		var flight: _InflightWarmup = _inflight[key] as _InflightWarmup
		if flight != null:
			flight.complete(Result.err_code(ERR_CANCELLED, "ShaderSystem disposed."))
	_inflight.clear()
	ShaderWarmer.clear_caches()
#endregion


#region 作用域注册接口
## 向注册表登记或更新指定作用域的预热配置资源，不触发磁盘加载。
func register_scope(scope_id: StringName, config: ShaderWarmupConfig) -> Result:
	return _registry.register(scope_id, config)


## 基于路径数组构造预热配置并注册到指定作用域。
func register_paths(
	scope_id: StringName,
	paths: Array[String],
	frame_budget_ms: float = ShaderWarmupConfig.DEFAULT_FRAME_BUDGET_MS,
	pin_in_asset_cache: bool = true
) -> Result:
	return _registry.register(scope_id, ShaderWarmupConfig.from_paths(paths, frame_budget_ms, pin_in_asset_cache))


## 注销作用域定义并立即解钉其不再被其他作用域共享的缓存资源。
func unregister_scope(scope_id: StringName) -> void:
	var to_unpin: Array[String] = _registry.unregister(scope_id)
	_unpin_paths(to_unpin)


## 查询指定着色器作用域是否已注册。
func has_scope(scope_id: StringName) -> bool:
	return _registry.has_scope(scope_id)


## 查询指定着色器作用域当前是否处于激活持有态。
func is_scope_active(scope_id: StringName) -> bool:
	return _registry.is_active(scope_id)
#endregion


#region 预热与租约生命周期接口
## 激活作用域并执行异步分帧预热，并发请求自动合并复用结果，失败或取消时自动回滚租约。
func acquire_scope(
	scope_id: StringName,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	if not _registry.has_scope(scope_id):
		return Result.err_ex(
			ERR_SCOPE_NOT_FOUND,
			"Shader scope '%s' is not registered." % String(scope_id),
			{"scope_id": String(scope_id)},
			false,
			null,
			FrameworkError.CATEGORY_NOT_FOUND
		)
	if token != null and token.is_cancelled():
		return Result.err_code(ERR_CANCELLED, "Shader scope warmup cancelled before start.")

	var new_lease: int = _registry.increment_lease(scope_id)
	if _inflight.has(scope_id):
		var existing: _InflightWarmup = _inflight[scope_id] as _InflightWarmup
		var shared_res: Result = existing.result if existing.done else await existing.finished
		if shared_res == null or shared_res.is_err():
			release_scope(scope_id)
			return shared_res if shared_res != null else Result.err_code(ERR_CANCELLED, "Shader warmup failed.")
		_notify_progress(on_progress, 1.0)
		return shared_res

	if new_lease > 1:
		_notify_progress(on_progress, 1.0)
		return Result.ok(ShaderWarmupReport.new())

	var flight := _InflightWarmup.new()
	_inflight[scope_id] = flight
	var warmup_res: Result = await _execute_scope_warmup(scope_id, on_progress, token)
	_inflight.erase(scope_id)
	flight.complete(warmup_res)

	if warmup_res.is_err():
		release_scope(scope_id)
	return warmup_res


## 去重后按序激活多个作用域并归一化汇总进度，任一失败即回滚本批次已获租约。
func acquire_scopes(
	scope_ids: Array[StringName],
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	var unique_ids: Array[StringName] = _dedupe_scope_ids(scope_ids)
	if unique_ids.is_empty():
		_notify_progress(on_progress, 1.0)
		return Result.ok(ShaderWarmupReport.new())

	var acquired: Array[StringName] = []
	var merged := ShaderWarmupReport.new()
	var total: int = unique_ids.size()

	for i: int in range(total):
		var sid: StringName = unique_ids[i]
		var step_cb := func(r: float) -> void:
			_notify_progress(on_progress, (float(i) + clampf(r, 0.0, 1.0)) / float(total))
		var res: Result = await acquire_scope(sid, step_cb, token)
		if res.is_err():
			release_scopes(acquired)
			return res
		acquired.append(sid)
		if res.value is ShaderWarmupReport:
			_merge_report(merged, res.value as ShaderWarmupReport)

	_notify_progress(on_progress, 1.0)
	return Result.ok(merged)


## 归还指定作用域一次租约，租约归零时解钉其独占的资产缓存。
func release_scope(scope_id: StringName) -> void:
	var to_unpin: Array[String] = _registry.decrement_lease(scope_id)
	_unpin_paths(to_unpin)


## 批量归还一组作用域的租约引用。
func release_scopes(scope_ids: Array[StringName]) -> void:
	for sid: StringName in scope_ids:
		release_scope(sid)


## 对临时路径集合执行一次性加载与分帧烘烤，不写入持久化作用域也不钉住缓存。
func warmup_transient(
	paths: Array[String],
	frame_budget_ms: float = ShaderWarmupConfig.DEFAULT_FRAME_BUDGET_MS,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	var cfg: ShaderWarmupConfig = ShaderWarmupConfig.from_paths(paths, frame_budget_ms, false)
	var valid_paths: Array[String] = cfg.get_valid_paths()
	if valid_paths.is_empty():
		_notify_progress(on_progress, 1.0)
		return Result.ok(ShaderWarmupReport.new())

	var load_res: Result = await _load_paths(valid_paths, func(r: float) -> void:
		_notify_progress(on_progress, r * 0.4)
	)
	if load_res.is_err():
		return load_res
	if token != null and token.is_cancelled():
		return Result.err_code(ERR_CANCELLED, "Transient shader warmup cancelled.")

	var loaded_map: Dictionary = load_res.value as Dictionary
	var resources: Array = _collect_resources(loaded_map)
	var report: ShaderWarmupReport = await _bake_resources(resources, cfg.frame_budget_ms, on_progress, 0.4, 0.6, token)
	if report.was_cancelled:
		return Result.err_code(ERR_CANCELLED, "Transient shader warmup cancelled during baking.")
	_notify_progress(on_progress, 1.0)
	return Result.ok(report)


## 对当前全部已激活作用域重新执行分帧补烤，用于画质或抗锯齿变更后重建管线。
func rewarm_active_scopes(
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	var active_ids: Array[StringName] = _registry.get_active_scope_ids()
	if active_ids.is_empty():
		_notify_progress(on_progress, 1.0)
		return Result.ok(ShaderWarmupReport.new())

	var merged := ShaderWarmupReport.new()
	var total: int = active_ids.size()
	for i: int in range(total):
		var sid: StringName = active_ids[i]
		var step_cb := func(r: float) -> void:
			_notify_progress(on_progress, (float(i) + clampf(r, 0.0, 1.0)) / float(total))
		var res: Result = await _execute_scope_warmup(sid, step_cb, token)
		if res.is_err():
			return res
		if res.value is ShaderWarmupReport:
			_merge_report(merged, res.value as ShaderWarmupReport)

	_notify_progress(on_progress, 1.0)
	return Result.ok(merged)
#endregion


#region 诊断查询接口
## 获取全部已注册作用域的运行期只读快照。
func get_scope_snapshots() -> Array[Dictionary]:
	return _registry.get_snapshots()


## 获取当前所有处于激活态的作用域标识列表。
func get_active_scope_ids() -> Array[StringName]:
	return _registry.get_active_scope_ids()


## 查询指定资源路径当前持有的跨作用域 Pin 引用计数。
func get_pin_ref_count(path: String) -> int:
	return _registry.get_pin_ref_count(path)
#endregion


#region 内部流水线辅助
## 执行单作用域完整加载、资产钉住与 GPU 分帧烘烤流水线，按 40% 加载加 60% 烘烤映射进度。
func _execute_scope_warmup(
	scope_id: StringName,
	on_progress: Callable,
	token: CancellationToken
) -> Result:
	var cfg: ShaderWarmupConfig = _registry.get_config(scope_id)
	if cfg == null:
		return Result.err_code(ERR_SCOPE_NOT_FOUND, "Shader scope '%s' disappeared." % String(scope_id))

	var valid_paths: Array[String] = cfg.get_valid_paths()
	if valid_paths.is_empty():
		_notify_progress(on_progress, 1.0)
		return Result.ok(ShaderWarmupReport.new())

	var load_res: Result = await _load_paths(valid_paths, func(r: float) -> void:
		_notify_progress(on_progress, r * 0.4)
	)
	if load_res.is_err():
		return load_res
	if token != null and token.is_cancelled():
		return Result.err_code(ERR_CANCELLED, "Shader scope '%s' cancelled after load." % String(scope_id))

	var loaded_map: Dictionary = load_res.value as Dictionary
	if cfg.pin_in_asset_cache and _registry.is_active(scope_id):
		var pin_candidates: Array[String] = []
		for p_key: Variant in loaded_map.keys():
			if loaded_map[p_key] is Resource:
				pin_candidates.append(str(p_key))
		var newly_pinned: Array[String] = _registry.commit_pins(scope_id, pin_candidates)
		_pin_paths(newly_pinned)

	var resources: Array = _collect_resources(loaded_map)
	var report: ShaderWarmupReport = await _bake_resources(resources, cfg.frame_budget_ms, on_progress, 0.4, 0.6, token)
	if report.was_cancelled:
		return Result.err_code(ERR_CANCELLED, "Shader scope '%s' cancelled during baking." % String(scope_id))

	if _logger != null:
		_logger.info(_LOG_TAG, "[%s] %s" % [String(scope_id), report.get_summary_text()])
	_notify_progress(on_progress, 1.0)
	return Result.ok(report)


## 优先经资产系统批量异步预载路径，未注入资产系统时回退同步加载。
func _load_paths(paths: Array[String], on_progress: Callable) -> Result:
	if _asset_system != null:
		return await _asset_system.preload_batch(paths, on_progress)

	var loaded_map: Dictionary = {}
	var total: int = paths.size()
	for i: int in range(total):
		var p: String = paths[i]
		loaded_map[p] = ResourceLoader.load(p)
		_notify_progress(on_progress, float(i + 1) / float(total))
	return Result.ok(loaded_map)


## 将资源列表交由 ShaderWarmer 分帧烘烤，并把内部完成比例映射至指定进度区间。
func _bake_resources(
	resources: Array,
	budget_ms: float,
	on_progress: Callable,
	base_ratio: float,
	span_ratio: float,
	token: CancellationToken
) -> ShaderWarmupReport:
	var bake_cb := func(done: int, total: int) -> void:
		if total > 0:
			_notify_progress(on_progress, base_ratio + span_ratio * (float(done) / float(total)))
	return await ShaderWarmer.warmup_resources_async(self, resources, budget_ms, bake_cb, token)


## 批量向资产系统钉住指定路径，防止激活期间资源被缓存淘汰。
func _pin_paths(paths: Array[String]) -> void:
	if _asset_system == null:
		return
	for p: String in paths:
		_asset_system.pin(p)


## 批量解除指定路径在资产系统中的缓存钉住状态。
func _unpin_paths(paths: Array[String]) -> void:
	if _asset_system == null:
		return
	for p: String in paths:
		_asset_system.unpin(p)


## 从加载结果字典提取全部有效 Resource 实例供烘烤管线消费。
static func _collect_resources(loaded_map: Dictionary) -> Array:
	var resources: Array = []
	for val: Variant in loaded_map.values():
		if val is Resource:
			resources.append(val)
	return resources


## 剔除空标识与重复项，保持原始声明顺序返回唯一作用域列表。
static func _dedupe_scope_ids(scope_ids: Array[StringName]) -> Array[StringName]:
	var unique: Array[StringName] = []
	var seen: Dictionary = {}
	for sid: StringName in scope_ids:
		if sid.is_empty() or seen.has(sid):
			continue
		seen[sid] = true
		unique.append(sid)
	return unique


## 将单个作用域的预热统计指标累加汇总至目标合并报告。
static func _merge_report(target: ShaderWarmupReport, part: ShaderWarmupReport) -> void:
	target.total_inputs += part.total_inputs
	target.extracted_count += part.extracted_count
	target.newly_baked += part.newly_baked
	target.skipped_cached += part.skipped_cached
	target.frames_used += part.frames_used
	target.total_cost_ms += part.total_cost_ms
	target.was_headless_skipped = target.was_headless_skipped or part.was_headless_skipped


## 校验进度回调有效性并将进度值钳制在 0.0 至 1.0 之间派发。
static func _notify_progress(cb: Callable, ratio: float) -> void:
	if cb.is_valid():
		cb.call(clampf(ratio, 0.0, 1.0))
#endregion
