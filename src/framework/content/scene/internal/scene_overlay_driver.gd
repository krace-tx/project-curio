class_name SceneOverlayDriver
extends RefCounted

## 按需瞬态加载遮罩（[BaseSceneLoadingOverlay]）生命周期托管驱动器（私有实现）。[br]
##
## [b]核心设计机制：[/b][br]
## 1. [b]会话级隔离（Per-Navigation Session）[/b]：每次导航创建独立会话实例，即使发生重入嵌套跳转也互不干扰；[br]
## 2. [b]延迟防闪烁（Delay Threshold）[/b]：通过帧时钟监听，若目标在 [member SceneNavOptions.overlay_delay_sec]（默认 200ms）内加载完，
##    全程不挂载或展示进度遮罩，静默走流式转场；[br]
## 3. [b]最短驻留防抽搐 + 即焚回收[/b]：一旦显影则保证至少驻留 [member SceneNavOptions.overlay_min_dwell_sec]（默认 300ms），
##    并在揭幕渐隐结束或异常中断时自动 [code]queue_free()[/code] 释放节点，确保零内存泄漏。

#region Constants & Inner Session
const LAYER_INDEX: int = 102

class OverlaySession extends RefCounted:
	var _layer: CanvasLayer
	var _assets: SceneAssetCoordinator
	var _opts: SceneNavOptions
	var _ctx: SceneTransitionContext

	var _overlay: BaseSceneLoadingOverlay = null
	var _active: bool = false
	var _has_overlay_spec: bool = false
	var _opening: bool = false
	var _shown: bool = false
	var _start_msec: int = 0
	var _shown_msec: int = 0
	var _last_ratio: float = 0.0
	var _last_phase: int = SceneNavOptions.LoadPhase.SCENE_LOAD
	var _last_hint: StringName = &""
	var _tree_ref: SceneTree = null

	func _init(
		layer: CanvasLayer,
		assets: SceneAssetCoordinator,
		opts: SceneNavOptions,
		ctx: SceneTransitionContext
	) -> void:
		_layer = layer
		_assets = assets
		_opts = opts
		_ctx = ctx
		_has_overlay_spec = opts != null and (
			is_instance_valid(opts.loading_overlay) or not opts.loading_overlay_path.is_empty()
		)

	func start() -> void:
		if _opts == null:
			return
		_active = true
		_start_msec = Time.get_ticks_msec()
		if not _has_overlay_spec:
			return
		if _opts.overlay_delay_sec <= 0.001:
			await _open_now()
		elif is_instance_valid(_layer) and _layer.is_inside_tree():
			_tree_ref = _layer.get_tree()
			if _tree_ref != null and not _tree_ref.process_frame.is_connected(_on_frame_tick):
				_tree_ref.process_frame.connect(_on_frame_tick)

	func report(ratio: float, phase: int, hint_key: StringName = &"") -> void:
		_last_ratio = maxf(_last_ratio, clampf(ratio, 0.0, 1.0))
		_last_phase = phase
		if not hint_key.is_empty():
			_last_hint = hint_key
		if _shown and is_instance_valid(_overlay):
			_overlay.update_progress(_last_ratio, _last_phase, _last_hint)
		_emit_external_progress(_last_ratio, _last_phase, _last_hint)

	func is_shown() -> bool:
		return _shown and is_instance_valid(_overlay)

	func finish_and_dispose(on_before_fade_out: Callable = Callable()) -> void:
		_active = false
		_disconnect_tick()
		while _opening and is_instance_valid(_layer) and _layer.is_inside_tree():
			await _layer.get_tree().process_frame

		if _shown and is_instance_valid(_overlay):
			_overlay.update_progress(1.0, SceneNavOptions.LoadPhase.READY, _last_hint)
			_emit_external_progress(1.0, SceneNavOptions.LoadPhase.READY, _last_hint)
			await _wait_min_dwell()
			if on_before_fade_out.is_valid():
				on_before_fade_out.call()
			if is_instance_valid(_overlay):
				await _overlay.close_overlay()
		else:
			_emit_external_progress(1.0, SceneNavOptions.LoadPhase.READY, _last_hint)

		_destroy_overlay_node()

	func abort_and_dispose() -> void:
		_active = false
		_disconnect_tick()
		if _shown and is_instance_valid(_overlay):
			await _overlay.close_overlay()
		_destroy_overlay_node()

	func _on_frame_tick() -> void:
		if not _active or _shown or _opening or _opts == null:
			return
		var elapsed_sec: float = float(Time.get_ticks_msec() - _start_msec) / 1000.0
		if elapsed_sec >= _opts.overlay_delay_sec:
			_disconnect_tick()
			_open_now()

	func _open_now() -> void:
		if not _active or _shown or _opening or not is_instance_valid(_layer):
			return
		_opening = true
		var resolved: BaseSceneLoadingOverlay = await _resolve_overlay_instance()
		if not _active or not is_instance_valid(_layer):
			if is_instance_valid(resolved):
				NodeTree.safe_free(resolved)
			_opening = false
			return
		if resolved != null:
			_overlay = resolved
			if _overlay.get_parent() == null:
				_layer.add_child(_overlay)
			_shown = true
			_shown_msec = Time.get_ticks_msec()
			_overlay.update_progress(_last_ratio, _last_phase, _last_hint)
			await _overlay.open_overlay(_ctx, _opts.loading_params if _opts != null else null)
			if is_instance_valid(_overlay):
				_overlay.update_progress(_last_ratio, _last_phase, _last_hint)
		_opening = false

	func _resolve_overlay_instance() -> BaseSceneLoadingOverlay:
		if _opts == null:
			return null
		if is_instance_valid(_opts.loading_overlay):
			return _opts.loading_overlay
		if _opts.loading_overlay_path.is_empty():
			return null
		var packed_res: Result = await _assets.load_packed_scene(_opts.loading_overlay_path)
		if packed_res.is_err():
			return null
		var packed := packed_res.value as PackedScene
		var inst: Node = packed.instantiate() if packed != null else null
		if inst is BaseSceneLoadingOverlay:
			return inst as BaseSceneLoadingOverlay
		if is_instance_valid(inst):
			inst.free()
		return null

	func _wait_min_dwell() -> void:
		if _opts == null or _opts.overlay_min_dwell_sec <= 0.0:
			return
		if not is_instance_valid(_layer) or not _layer.is_inside_tree():
			return
		if DisplayServer.get_name().to_lower() == "headless":
			return
		var shown_sec: float = float(Time.get_ticks_msec() - _shown_msec) / 1000.0
		var remain_sec: float = _opts.overlay_min_dwell_sec - shown_sec
		if remain_sec > 0.01:
			await _layer.get_tree().create_timer(remain_sec, true, false, true).timeout

	func _emit_external_progress(ratio: float, phase: int, hint_key: StringName) -> void:
		if _opts == null or not _opts.on_progress.is_valid():
			return
		var argc: int = _opts.on_progress.get_argument_count()
		if argc >= 3:
			_opts.on_progress.call(ratio, phase, hint_key)
		elif argc == 2:
			_opts.on_progress.call(ratio, phase)
		else:
			_opts.on_progress.call(ratio)

	func _disconnect_tick() -> void:
		if _tree_ref != null and _tree_ref.process_frame.is_connected(_on_frame_tick):
			_tree_ref.process_frame.disconnect(_on_frame_tick)
		_tree_ref = null

	func _destroy_overlay_node() -> void:
		var target: BaseSceneLoadingOverlay = _overlay
		if target == null and _opts != null and is_instance_valid(_opts.loading_overlay):
			target = _opts.loading_overlay
		if is_instance_valid(target):
			if target.get_parent() != null:
				target.get_parent().remove_child(target)
			NodeTree.safe_free(target)
		if _opts != null:
			_opts.loading_overlay = null
		_overlay = null
		_shown = false
#endregion


#region Driver Host State & API
var _host_node: Node
var _assets: SceneAssetCoordinator
var _layer: CanvasLayer


func _init(host_node: Node, assets: SceneAssetCoordinator) -> void:
	_host_node = host_node
	_assets = assets
	_layer = CanvasLayer.new()
	_layer.layer = LAYER_INDEX
	NodeTree.mount_required(_layer, _host_node, "LoadingOverlayLayer")


func create_session(opts: SceneNavOptions, ctx: SceneTransitionContext) -> OverlaySession:
	return OverlaySession.new(_layer, _assets, opts, ctx)


func dispose() -> void:
	if is_instance_valid(_layer):
		NodeTree.clear_children(_layer)
		_layer.queue_free()
	_layer = null
#endregion
