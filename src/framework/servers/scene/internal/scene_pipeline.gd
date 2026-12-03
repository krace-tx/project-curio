class_name ScenePipeline
extends RefCounted

## 6 阶段单主干确定性场景流转编排器（私有实现）。[br]
##
## [b]核心设计原理：[/b][br]
## 1. [b]单一管线消除分支复制[/b]：统一串联 Stage 1（前置减负）➔ Stage 2（按序先行卸载或定格）➔ Stage 3（四段自适应加权预载与隐身入树）
##    ➔ Stage 4（揭幕信号与流式/遮罩过渡）➔ Stage 5（后置退出或快照休眠）➔ Stage 6（平稳空闲窗）；[br]
## 2. [b]先卸后载自愈保护[/b]：在 [constant SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT] 销毁旧场景前先预检目标路径，并暂存轻量栈帧快照，
##    一旦加载中途异常立即自动重建原栈顶场景，彻底消除空树黑屏风险。

#region Error Codes & State
const ERR_EMPTY_PATH: String = "Scene.EmptyPath"
const ERR_INVALID_SCENE: String = "Scene.InvalidScene"
const ERR_NOT_FOUND: String = "Scene.NotFound"
const ERR_INVALID_ROOT: String = "Scene.InvalidRoot"
const ERR_STACK_OVERFLOW: String = "Scene.StackOverflow"
const ERR_STACK_UNDERFLOW: String = "Scene.StackUnderflow"
const ERR_STACK_NOT_EMPTY: String = "Scene.StackNotEmpty"

var _host_node: Node
var _stack: SceneStack
var _transition: SceneTransition
var _assets: SceneAssetCoordinator
var _overlay_driver: SceneOverlayDriver
#endregion


#region Lifecycle
func _init(
	host_node: Node,
	stack: SceneStack,
	transition: SceneTransition,
	assets: SceneAssetCoordinator,
	overlay_driver: SceneOverlayDriver
) -> void:
	_host_node = host_node
	_stack = stack
	_transition = transition
	_assets = assets
	_overlay_driver = overlay_driver
#endregion


#region Navigation Operations
## 执行 Replace 6 阶段替换流水线。
func execute_replace(
	path: String,
	params: BaseParams,
	transition: int,
	options: SceneNavOptions
) -> Result:
	if path.is_empty():
		return _param_err(ERR_EMPTY_PATH, "Replace failed: scene path is empty.")

	var loop_idx: int = _stack.index_of(path)
	if loop_idx >= 0 and loop_idx < _stack.depth() - 1:
		return await execute_pop_to(loop_idx, params, transition, options)

	if not _assets.exists(path):
		return Result.err_ex(ERR_NOT_FOUND, "Scene file not found: %s" % path, {"path": path}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)

	var opts: SceneNavOptions = options if options != null else SceneNavOptions.default_options()
	var old_entry: Dictionary = _stack.top_entry()
	var old_scene: BaseScene = old_entry.get("scene") as BaseScene if not old_entry.is_empty() else null
	var rollback_path: String = String(old_entry.get("path", ""))
	var rollback_params: BaseParams = old_entry.get("params") as BaseParams

	var order: int = _resolve_load_order(opts.load_order, old_scene)
	var ctx := SceneTransitionContext.new(&"replace", rollback_path, path, order, opts.memory_policy, transition)

	_transition.acquire_shield()
	if is_instance_valid(old_scene):
		await _invoke_hook_1(old_scene, &"_on_prepare_exit", ctx)
		old_scene.cancel_tasks("Scene replaced.")
		old_scene.process_mode = Node.PROCESS_MODE_DISABLED

	# Stage 2: 若为净底图先卸后载，立即截屏托底并销毁旧场景释放内存峰值
	if order == SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT and not old_entry.is_empty():
		_transition.capture_clean_plate()
		_stack.pop_entry()
		await _finalize_exiting_scene(old_scene, old_entry, "Scene exited before load.")
		old_scene = null
		_assets.apply_under_shield_policy(opts.memory_policy)

	# Stage 3: 启动瞬态遮罩会话并执行四段加权加载 + 隐身 _on_enter
	var session: SceneOverlayDriver.OverlaySession = _overlay_driver.create_session(opts, ctx)
	await session.start()
	var prep_res: Result = await _stage_incoming_scene(path, params, session, old_scene, transition, true)
	if prep_res.is_err():
		if order == SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT and _stack.is_empty() and not rollback_path.is_empty():
			await _recover_previous_scene(rollback_path, rollback_params)
		await session.abort_and_dispose()
		_transition.clear_clean_plate()
		_transition.release_shield()
		return prep_res

	var new_entry: Dictionary = prep_res.value as Dictionary
	var new_scene: BaseScene = new_entry.get("scene") as BaseScene

	# Stage 4: 揭幕首帧与视觉过渡（兼容 _on_enter 内部发起嵌套重定向）
	await _reveal_and_animate(session, old_entry, old_scene, new_entry, new_scene, transition, "replace", opts.duration_override, true)

	# Stage 5: 若为先载后卸，在揭幕动画落定后退出并销毁旧场景
	if is_instance_valid(old_scene):
		await _finalize_exiting_scene(old_scene, old_entry, "Scene exited after replace.")

	_transition.release_shield()
	return Result.ok(ctx)


## 执行 Push 6 阶段压栈流水线（栈底热休眠并保持 Pin 租约）。
func execute_push(
	path: String,
	params: BaseParams,
	transition: int,
	options: SceneNavOptions
) -> Result:
	if path.is_empty():
		return _param_err(ERR_EMPTY_PATH, "Push failed: scene path is empty.")

	var existing_idx: int = _stack.index_of(path)
	if existing_idx >= 0:
		if existing_idx == _stack.depth() - 1:
			return Result.ok()
		return await execute_pop_to(existing_idx, params, transition, options)

	if _stack.depth() >= SceneStack.MAX_DEPTH:
		return Result.err_ex(ERR_STACK_OVERFLOW, "Push failed: scene stack is full (max %d)." % SceneStack.MAX_DEPTH, {"path": path}, false, null, FrameworkError.CATEGORY_STATE)
	if not _assets.exists(path):
		return Result.err_ex(ERR_NOT_FOUND, "Scene file not found: %s" % path, {"path": path}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)

	var opts: SceneNavOptions = options if options != null else SceneNavOptions.default_options()
	var old_entry: Dictionary = _stack.top_entry()
	var old_scene: BaseScene = old_entry.get("scene") as BaseScene if not old_entry.is_empty() else null
	var ctx := SceneTransitionContext.new(&"push", _stack.current_path(), path, SceneLoadOrder.STAGED_LOAD_FIRST, opts.memory_policy, transition)

	_transition.acquire_shield()
	if is_instance_valid(old_scene):
		await _invoke_hook_1(old_scene, &"_on_prepare_exit", ctx)
		await _invoke_hook_0(old_scene, &"_on_pause")
		old_scene.process_mode = Node.PROCESS_MODE_DISABLED

	var session: SceneOverlayDriver.OverlaySession = _overlay_driver.create_session(opts, ctx)
	await session.start()
	var prep_res: Result = await _stage_incoming_scene(path, params, session, old_scene, transition, false)
	if prep_res.is_err():
		if is_instance_valid(old_scene):
			_stack.wake_entry(old_entry)
			await _invoke_hook_1(old_scene, &"_on_resume", null)
		await session.abort_and_dispose()
		_transition.clear_clean_plate()
		_transition.release_shield()
		return prep_res

	var new_entry: Dictionary = prep_res.value as Dictionary
	var new_scene: BaseScene = new_entry.get("scene") as BaseScene
	await _reveal_and_animate(session, old_entry, old_scene, new_entry, new_scene, transition, "push", opts.duration_override, false)

	if _stack.has_entry(old_entry) and _stack.current() != old_scene:
		_stack.sleep_entry(old_entry)

	_transition.release_shield()
	return Result.ok(ctx)


## 执行 Pop 退栈流水线。
func execute_pop(params: BaseParams, transition: int, options: SceneNavOptions) -> Result:
	if _stack.depth() < 2:
		return Result.err_ex(ERR_STACK_UNDERFLOW, "Pop failed: scene stack is too shallow (depth=%d)." % _stack.depth(), {"depth": _stack.depth()}, false, null, FrameworkError.CATEGORY_STATE)
	return await execute_pop_to(_stack.depth() - 2, params, transition, options)


## 收环出栈至指定下标 [param idx] 层。
func execute_pop_to(
	idx: int,
	params: BaseParams,
	transition: int,
	options: SceneNavOptions
) -> Result:
	if idx < 0 or idx >= _stack.depth() - 1:
		return _param_err(ERR_STACK_UNDERFLOW, "Pop_to failed: invalid target index %d (depth=%d)." % [idx, _stack.depth()])

	var opts: SceneNavOptions = options if options != null else SceneNavOptions.default_options()
	var top_entry: Dictionary = _stack.pop_entry()
	var top_scene: BaseScene = top_entry.get("scene") as BaseScene
	var target_preview: Dictionary = _stack.entry_at(idx)
	var ctx := SceneTransitionContext.new(&"pop", String(top_entry.get("path", "")), String(target_preview.get("path", "")), SceneLoadOrder.STAGED_LOAD_FIRST, opts.memory_policy, transition)

	_transition.acquire_shield()
	if is_instance_valid(top_scene):
		await _invoke_hook_1(top_scene, &"_on_prepare_exit", ctx)
		top_scene.cancel_tasks("Scene popped.")
		top_scene.process_mode = Node.PROCESS_MODE_DISABLED
		if transition == SceneTransitionType.CLEAN_PLATE or _transition.contains_3d_world(top_scene):
			_transition.capture_clean_plate()

	while _stack.depth() > idx + 1:
		var mid_entry: Dictionary = _stack.pop_entry()
		var mid_scene: BaseScene = mid_entry.get("scene") as BaseScene
		await _finalize_exiting_scene(mid_scene, mid_entry, "Scene popped by loop resolution.")

	var target_entry: Dictionary = _stack.top_entry()
	var target_scene: BaseScene = target_entry.get("scene") as BaseScene
	if is_instance_valid(target_scene):
		_stack.wake_entry(target_entry)
		await _invoke_hook_1(target_scene, &"_on_resume", params)
		if _stack.current() == target_scene and is_instance_valid(target_scene):
			target_scene._on_reveal()

	if is_instance_valid(top_scene):
		if _stack.current() == target_scene and is_instance_valid(target_scene):
			await _transition.play(top_scene, target_scene, transition, "pop", opts.duration_override)
		_transition.clear_clean_plate()
		await _finalize_exiting_scene(top_scene, top_entry, "Scene exited after pop.")

	_transition.release_shield()
	return Result.ok(ctx)


## 将首屏或编辑器直跑场景绑定为栈底。
func execute_bind(path: String, scene: BaseScene, params: BaseParams) -> Result:
	if path.is_empty():
		return _param_err(ERR_EMPTY_PATH, "Bind failed: path is empty.")
	if not is_instance_valid(scene):
		return _param_err(ERR_INVALID_SCENE, "Bind failed: scene instance is invalid.")
	if not _stack.is_empty():
		return Result.err_ex(ERR_STACK_NOT_EMPTY, "Bind failed: scene stack is not empty.", {"path": path}, false, null, FrameworkError.CATEGORY_STATE)

	if scene.get_parent() != _stack.host():
		if scene.is_inside_tree():
			await scene.get_tree().process_frame
		if is_instance_valid(scene) and scene.get_parent() != _stack.host():
			scene.reparent(_stack.host(), false)
	if not is_instance_valid(scene):
		return Result.err_ex(ERR_INVALID_SCENE, "Bind failed: scene was freed during reparent.", {"path": path}, false, null, FrameworkError.CATEGORY_STATE)

	var preload_paths: Array[String] = scene._get_preload_assets(params)
	var shader_scopes: Array[StringName] = scene._get_shader_scopes(params)
	var shader_paths: Array[String] = scene._get_warmup_shaders(params)
	var all_paths: Array[String] = [path]
	all_paths.append_array(preload_paths)
	var leased: Array[String] = _assets.acquire_lease(all_paths)
	if not preload_paths.is_empty():
		await _assets.preload_dependencies(preload_paths)

	var leased_scopes: Array[StringName] = []
	var temp_scope: StringName = &""
	if not shader_scopes.is_empty() or not shader_paths.is_empty():
		var shd_res: Result = await _assets.acquire_shader_scopes(path, shader_scopes, shader_paths)
		if shd_res.is_ok() and shd_res.value is Dictionary:
			var shd_dict: Dictionary = shd_res.value as Dictionary
			leased_scopes = _to_string_name_array(shd_dict.get("scopes", []))
			temp_scope = StringName(str(shd_dict.get("temp_scope", "")))

	var entry: Dictionary = _stack.make_entry(path, scene, params, leased, leased_scopes, temp_scope)
	_stack.push_entry(entry)
	_stack.wake_entry(entry)
	await _invoke_hook_1(scene, &"_on_enter", params)
	if is_instance_valid(scene) and _stack.current() == scene:
		scene._on_reveal()
	var ctx := SceneTransitionContext.new(&"bind", "", path, SceneLoadOrder.STAGED_LOAD_FIRST, SceneMemoryPolicy.KEEP_WARM, SceneTransitionType.NONE)
	return Result.ok(ctx)


## 静默预加载目标场景及其附加依赖资源（不实例化节点）。
func preload_scene_silent(path: String, extra_assets: Array[String], on_progress: Callable) -> Result:
	if path.is_empty():
		return _param_err(ERR_EMPTY_PATH, "Preload failed: scene path is empty.")
	var batch: Array[String] = [path]
	batch.append_array(extra_assets)
	return await _assets.preload_dependencies(batch, on_progress)
#endregion


#region Internal Stage 3 & Stage 4 Helpers
func _stage_incoming_scene(
	path: String,
	params: BaseParams,
	session: SceneOverlayDriver.OverlaySession,
	old_scene: BaseScene,
	transition: int,
	pop_old_before_mount: bool
) -> Result:
	var p1_cb := func(r: float) -> void:
		session.report(r * 0.35, SceneLoadPhase.SCENE_LOAD)
	var loaded_res: Result = await _assets.load_packed_scene(path, p1_cb)
	if loaded_res.is_err():
		return loaded_res

	var packed := loaded_res.value as PackedScene
	var raw_node: Node = packed.instantiate()
	if not (raw_node is BaseScene):
		if is_instance_valid(raw_node):
			raw_node.free()
		return Result.err_ex(ERR_INVALID_ROOT, "Scene root node must extend BaseScene: %s." % path, {"path": path}, false, null, FrameworkError.CATEGORY_VALIDATION)

	var new_scene := raw_node as BaseScene
	var preload_paths: Array[String] = new_scene._get_preload_assets(params)
	var shader_scopes: Array[StringName] = new_scene._get_shader_scopes(params)
	var shader_paths: Array[String] = new_scene._get_warmup_shaders(params)
	var has_shaders: bool = not shader_scopes.is_empty() or not shader_paths.is_empty()
	var weights: Vector3 = _compute_tail_weights(not preload_paths.is_empty(), has_shaders)

	var all_lease_paths: Array[String] = [path]
	all_lease_paths.append_array(preload_paths)
	var leased: Array[String] = _assets.acquire_lease(all_lease_paths)

	var cursor: float = 0.35
	if not preload_paths.is_empty():
		var w_pre: float = weights.x
		var p2_cb := func(r: float) -> void:
			session.report(cursor + r * w_pre, SceneLoadPhase.ASSET_PRELOAD)
		var pre_res: Result = await _assets.preload_dependencies(preload_paths, p2_cb)
		if pre_res.is_err():
			_assets.release_lease(leased)
			new_scene.free()
			return pre_res
		cursor += w_pre

	var leased_scopes: Array[StringName] = []
	var temp_scope: StringName = &""
	if has_shaders:
		var w_shd: float = weights.y
		var p3_cb := func(r: float) -> void:
			session.report(cursor + r * w_shd, SceneLoadPhase.SHADER_WARMUP)
		var shd_res: Result = await _assets.acquire_shader_scopes(path, shader_scopes, shader_paths, p3_cb)
		if shd_res.is_err():
			_assets.release_lease(leased)
			new_scene.free()
			return shd_res
		if shd_res.value is Dictionary:
			var shd_dict: Dictionary = shd_res.value as Dictionary
			leased_scopes = _to_string_name_array(shd_dict.get("scopes", []))
			temp_scope = StringName(str(shd_dict.get("temp_scope", "")))
		cursor += w_shd

	if is_instance_valid(old_scene) and not _transition.has_clean_plate():
		if transition == SceneTransitionType.CLEAN_PLATE or _transition.contains_3d_world(old_scene) or _transition.contains_3d_world(new_scene):
			_transition.capture_clean_plate()

	if pop_old_before_mount and not _stack.is_empty() and (_stack.top_entry().get("scene") as BaseScene) == old_scene:
		_stack.pop_entry()

	var new_entry: Dictionary = _stack.make_entry(path, new_scene, params, leased, leased_scopes, temp_scope)
	var mount_res: Result = _stack.mount_cloaked(new_entry)
	if mount_res.is_err():
		_assets.release_lease(leased)
		_assets.release_shader_scopes(leased_scopes, temp_scope)
		return mount_res

	_stack.push_entry(new_entry)
	var w_enter: float = weights.z
	session.report(cursor, SceneLoadPhase.SCENE_ENTER)
	new_scene.set_enter_progress_sink(func(sub_r: float, hint: StringName) -> void:
		session.report(cursor + sub_r * w_enter, SceneLoadPhase.SCENE_ENTER, hint)
	)
	await _invoke_hook_1(new_scene, &"_on_enter", params)
	if is_instance_valid(new_scene):
		new_scene.set_enter_progress_sink(Callable())
	if is_instance_valid(_host_node) and _host_node.is_inside_tree():
		await _host_node.get_tree().process_frame
	return Result.ok(new_entry)


func _reveal_and_animate(
	session: SceneOverlayDriver.OverlaySession,
	old_entry: Dictionary,
	old_scene: BaseScene,
	new_entry: Dictionary,
	new_scene: BaseScene,
	transition: int,
	op: String,
	duration_override: float,
	hide_old_under_overlay: bool
) -> void:
	var still_top: bool = (_stack.current() == new_scene and is_instance_valid(new_scene))
	if not still_top:
		await session.abort_and_dispose()
		return

	if session.is_shown():
		await session.finish_and_dispose(func() -> void:
			_stack.uncloak_entry(new_entry)
			_transition.clear_clean_plate()
			if hide_old_under_overlay and is_instance_valid(old_scene):
				_stack.sleep_entry(old_entry)
			if is_instance_valid(new_scene) and _stack.current() == new_scene:
				new_scene._on_reveal()
		)
	else:
		await session.finish_and_dispose()
		if hide_old_under_overlay and _transition.has_clean_plate() and is_instance_valid(old_scene):
			_stack.sleep_entry(old_entry)
		_stack.uncloak_entry(new_entry)
		if is_instance_valid(new_scene) and _stack.current() == new_scene:
			new_scene._on_reveal()
			await _transition.play(old_scene, new_scene, transition, op, duration_override)
		_transition.clear_clean_plate()


func _recover_previous_scene(rollback_path: String, rollback_params: BaseParams) -> void:
	var rec_loaded: Result = await _assets.load_packed_scene(rollback_path)
	if rec_loaded.is_err():
		return
	var packed := rec_loaded.value as PackedScene
	var inst: Node = packed.instantiate() if packed != null else null
	if not (inst is BaseScene):
		if is_instance_valid(inst):
			inst.free()
		return
	var rec_scene := inst as BaseScene
	var leased: Array[String] = _assets.acquire_lease([rollback_path])
	var entry: Dictionary = _stack.make_entry(rollback_path, rec_scene, rollback_params, leased)
	if _stack.mount_cloaked(entry).is_ok():
		_stack.push_entry(entry)
		await _invoke_hook_1(rec_scene, &"_on_enter", rollback_params)
		_stack.uncloak_entry(entry)
		if is_instance_valid(rec_scene):
			rec_scene._on_reveal()


func _finalize_exiting_scene(scene: BaseScene, entry: Dictionary, reason: String) -> void:
	if is_instance_valid(scene):
		await _invoke_hook_0(scene, &"_on_exit")
		if is_instance_valid(scene):
			scene.cancel_tasks(reason)
			NodeTree.safe_free(scene)
	_assets.release_lease(_extract_leased(entry))
	_assets.release_shader_scopes(
		_extract_leased_shader_scopes(entry),
		StringName(str(entry.get("temp_shader_scope", "")))
	)


func _resolve_load_order(requested: int, old_scene: BaseScene) -> int:
	if requested != SceneLoadOrder.AUTO:
		return requested
	if is_instance_valid(old_scene) and _transition.contains_3d_world(old_scene):
		return SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT
	return SceneLoadOrder.STAGED_LOAD_FIRST


static func _compute_tail_weights(has_preload: bool, has_shaders: bool) -> Vector3:
	var raw_pre: float = 35.0 if has_preload else 0.0
	var raw_shd: float = 20.0 if has_shaders else 0.0
	var raw_ent: float = 10.0
	var sum_raw: float = raw_pre + raw_shd + raw_ent
	var span: float = 0.65
	return Vector3(span * (raw_pre / sum_raw), span * (raw_shd / sum_raw), span * (raw_ent / sum_raw))


static func _extract_leased(entry: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if entry.is_empty():
		return out
	var raw: Array = entry.get("leased_assets", [])
	for item: Variant in raw:
		out.append(String(item))
	return out


static func _extract_leased_shader_scopes(entry: Dictionary) -> Array[StringName]:
	if entry.is_empty():
		return []
	return _to_string_name_array(entry.get("leased_shader_scopes", []))


static func _to_string_name_array(raw: Variant) -> Array[StringName]:
	var out: Array[StringName] = []
	if not (raw is Array):
		return out
	for item: Variant in (raw as Array):
		var sid := StringName(str(item))
		if not sid.is_empty():
			out.append(sid)
	return out


func _invoke_hook_0(scene: BaseScene, method: StringName) -> void:
	if not is_instance_valid(scene):
		return
	_stack.enter_hook()
	@warning_ignore("redundant_await")
	await scene.call(method)
	_stack.exit_hook()


func _invoke_hook_1(scene: BaseScene, method: StringName, arg: Variant) -> void:
	if not is_instance_valid(scene):
		return
	_stack.enter_hook()
	@warning_ignore("redundant_await")
	await scene.call(method, arg)
	_stack.exit_hook()


static func _param_err(code: String, msg: String) -> Result:
	return Result.err_ex(code, msg, {}, false, null, FrameworkError.CATEGORY_PARAM)
#endregion
