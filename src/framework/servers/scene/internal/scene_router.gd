class_name SceneRouter
extends BaseSceneRouter

## 顶层场景路由与 6 阶段转场调度门面实现 (Scene Router Facade)。[br]
##
## [b]核心职责与设计哲学：[/b][br]
## 1. [b]极简门面与强兼容 API[/b]：对外统一暴露 [method replace] / [method push] / [method pop] / [method bind] / [method preload_scene]；[br]
## 2. [b]无死锁重入安全队列（Reentrant-Safe Signal Queue）[/b]：基于信号票据实现零轮询串行消费，支持在生命周期钩子内安全发起嵌套重定向；[br]
## 3. [b]可取消尾帧窗口托管（Stage 6 Post-Nav Scope）[/b]：转场结束后异步驱动新场景 [method BaseScene._on_settled] 与增量内存修剪；
##    一旦新导航请求入队立即取消上一轮尾帧任务，绝不与下一轮转场动画争抢主线程；[br]
## 4. [b]显式依赖注入[/b]：底层资产加载与日志均通过构造注入解耦，零隐式全局依赖。

#region Module Dependency Manifest
const MODULE_ID: StringName = &"scene"
const REQUIRED_MODULES: Array[StringName] = [&"asset"]
const OPTIONAL_MODULES: Array[StringName] = [&"shader", &"logger"]
#endregion

#region Inner Ticket Type
class _NavTicket extends RefCounted:
	signal completed(result: Result)
	var op: String
	var path: String
	var params: BaseParams
	var transition: int
	var options: SceneNavOptions
	var bound_scene: BaseScene
	var done: bool = false
	var result: Result = null

	func _init(
		p_op: String,
		p_path: String,
		p_params: BaseParams,
		p_transition: int,
		p_options: SceneNavOptions = null,
		p_scene: BaseScene = null
	) -> void:
		op = p_op
		path = p_path
		params = p_params
		transition = p_transition
		options = p_options
		bound_scene = p_scene

	func resolve(p_result: Result) -> void:
		if done:
			return
		done = true
		result = p_result
		completed.emit(p_result)
#endregion

#region Private State
var _asset_system: BaseAssetSystem
var _shader_system: BaseShaderSystem
var _logger: BaseFrameworkLogger

var _assets: SceneAssetCoordinator
var _transition: SceneTransition
var _overlay_driver: SceneOverlayDriver
var _stack: SceneStack
var _pipeline: ScenePipeline
var _post_nav_scope: TaskScope

var _active_workers: int = 0
var _nav_version: int = 0
var _pending: Array[_NavTicket] = []
#endregion


#region Lifecycle
func _init(
	asset_system: BaseAssetSystem = null,
	logger: BaseFrameworkLogger = null,
	shader_system: BaseShaderSystem = null
) -> void:
	_asset_system = asset_system
	_shader_system = shader_system
	_logger = logger
	_assets = SceneAssetCoordinator.new(_asset_system, _shader_system)
	_transition = SceneTransition.new(self)
	_overlay_driver = SceneOverlayDriver.new(self, _assets)
	_stack = SceneStack.new(self)
	_pipeline = ScenePipeline.new(self, _stack, _transition, _assets, _overlay_driver)
	_post_nav_scope = TaskScope.new(self, "ScenePostNav", false)


func initialize() -> Result:
	return Result.ok()


func _enter_tree() -> void:
	if EventBus != null:
		if not EventBus.app_paused.is_connected(_on_app_paused):
			EventBus.app_paused.connect(_on_app_paused)
		if not EventBus.app_resumed.is_connected(_on_app_resumed):
			EventBus.app_resumed.connect(_on_app_resumed)


func _exit_tree() -> void:
	_disconnect_bus()


func dispose() -> void:
	_disconnect_bus()
	if _post_nav_scope != null:
		_post_nav_scope.dispose("SceneRouter disposed.")
	for ticket: _NavTicket in _pending:
		ticket.resolve(Result.err_code("Scene.Disposed", "SceneRouter was disposed before request could execute."))
	_pending.clear()
	if _stack != null:
		_stack.dispose()
	if _overlay_driver != null:
		_overlay_driver.dispose()
	if _transition != null:
		_transition.dispose()
	if _assets != null:
		_assets.dispose()
	if is_inside_tree():
		queue_free()


func set_asset_system(asset_system: BaseAssetSystem) -> void:
	_asset_system = asset_system
	if _assets != null:
		_assets.set_asset_service(asset_system)


func set_logger(logger: BaseFrameworkLogger) -> void:
	_logger = logger


## 供诊断与单元测试读取当前栈级资产租约引用计数。
func get_asset_pin_count(path: String) -> int:
	return _assets.get_pin_ref_count(path) if _assets != null else 0
#endregion


#region Public Queries
func current() -> BaseScene:
	return _stack.current()


func current_path() -> String:
	return _stack.current_path()


func depth() -> int:
	return _stack.depth()


func is_empty() -> bool:
	return _stack.is_empty()


func is_transitioning() -> bool:
	return _active_workers > 0 or not _pending.is_empty()
#endregion


#region Public Navigation & Preload Operations
func replace(
	path: String,
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result:
	return await _enqueue("replace", path, params, transition, options)


func push(
	path: String,
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result:
	return await _enqueue("push", path, params, transition, options)


func pop(
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result:
	return await _enqueue("pop", "", params, transition, options)


func bind(path: String, scene: BaseScene, params: BaseParams = null) -> Result:
	return await _enqueue("bind", path, params, SceneTransitionType.NONE, null, scene)


func preload_scene(
	path: String,
	extra_assets: Array[String] = [],
	on_progress: Callable = Callable()
) -> Result:
	return await _pipeline.preload_scene_silent(path, extra_assets, on_progress)
#endregion


#region Reentrant-Safe Queue & Post-Navigation Phase
func _enqueue(
	op: String,
	path: String,
	params: BaseParams,
	transition: int,
	options: SceneNavOptions = null,
	bound_scene: BaseScene = null
) -> Result:
	_cancel_post_nav("Preempted by incoming scene request.")
	var ticket := _NavTicket.new(op, path, params, transition, options, bound_scene)
	_pending.append(ticket)

	if _active_workers == 0 or _stack.is_in_lifecycle_hook():
		await _process_queue()

	if not ticket.done:
		await ticket.completed
	return ticket.result


func _process_queue() -> void:
	_active_workers += 1
	while not _pending.is_empty():
		_cancel_post_nav("Starting next scene ticket.")
		var req: _NavTicket = _pending.pop_front()
		_nav_version += 1
		var exec_version: int = _nav_version
		var raw_res: Result = await _dispatch_ticket(req)

		if raw_res.is_err():
			_log_error("%s" % str(raw_res.error))
			if EventBus != null:
				EventBus.scene_change_failed.emit(req.path)
			req.resolve(raw_res)
			continue

		var ctx: SceneTransitionContext = raw_res.value as SceneTransitionContext
		var clean_ok: Result = Result.ok()
		if exec_version == _nav_version:
			var active_path: String = _stack.current_path()
			_log_info("Now at '%s'." % active_path)
			if EventBus != null:
				EventBus.scene_changed.emit(active_path)
			if _pending.is_empty() and ctx != null:
				_launch_post_nav_phase(_stack.current(), ctx)

		req.resolve(clean_ok)
	_active_workers -= 1


func _dispatch_ticket(req: _NavTicket) -> Result:
	match req.op:
		"replace":
			return await _pipeline.execute_replace(req.path, req.params, req.transition, req.options)
		"push":
			return await _pipeline.execute_push(req.path, req.params, req.transition, req.options)
		"pop":
			return await _pipeline.execute_pop(req.params, req.transition, req.options)
		"bind":
			return await _pipeline.execute_bind(req.path, req.bound_scene, req.params)
		_:
			return Result.err_code("Scene.UnknownOperation", "Unknown scene operation: %s" % req.op)


func _launch_post_nav_phase(target_scene: BaseScene, ctx: SceneTransitionContext) -> void:
	if _post_nav_scope == null or _post_nav_scope.is_disposed():
		return
	var token: CancellationToken = _post_nav_scope.get_token()
	_run_post_nav_coro(target_scene, ctx, token)


func _run_post_nav_coro(target_scene: BaseScene, ctx: SceneTransitionContext, token: CancellationToken) -> void:
	if token.is_cancelled():
		return
	if is_instance_valid(self) and is_inside_tree():
		await get_tree().process_frame
	if token.is_cancelled():
		return
	if is_instance_valid(target_scene) and _stack.current() == target_scene:
		@warning_ignore("redundant_await")
		await target_scene._on_settled(ctx, token)
	if token.is_cancelled():
		return
	await _assets.apply_post_transition_policy(self, ctx.memory_policy, token)


func _cancel_post_nav(reason: String) -> void:
	if _post_nav_scope != null and not _post_nav_scope.is_disposed():
		_post_nav_scope.cancel_all(reason)
#endregion


#region App Pause / Resume Top-Scene Forwarding & Logging
func _on_app_paused() -> void:
	var top: BaseScene = _stack.current()
	if is_instance_valid(top):
		top._on_pause()


func _on_app_resumed() -> void:
	var top: BaseScene = _stack.current()
	if is_instance_valid(top):
		top._on_resume(null)


func _disconnect_bus() -> void:
	if EventBus != null:
		if EventBus.app_paused.is_connected(_on_app_paused):
			EventBus.app_paused.disconnect(_on_app_paused)
		if EventBus.app_resumed.is_connected(_on_app_resumed):
			EventBus.app_resumed.disconnect(_on_app_resumed)


func _log_info(message: String) -> void:
	if _logger != null:
		_logger.info("SceneRouter", message)
	else:
		RawLog.write(LogLevel.INFO, "SceneRouter", message)


func _log_error(message: String) -> void:
	if _logger != null:
		_logger.error("SceneRouter", message)
	else:
		RawLog.write(LogLevel.ERROR, "SceneRouter", message)
#endregion
