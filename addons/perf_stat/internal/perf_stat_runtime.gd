extends Node

## 运行时性能监控核心调度器，负责逐帧采样、诊断分析、按需开关 GPU 计时与驱动 HUD 重绘

const StatRegistry = preload("core/stat_registry.gd")
const StatScreenFeed = preload("core/stat_screen_feed.gd")
const StatScopeProfiler = preload("core/stat_scope_profiler.gd")
const StatCommandRouter = preload("core/stat_command_router.gd")
const StatDiagnosticAnalyzer = preload("core/stat_diagnostic_analyzer.gd")

const StripStatProvider = preload("providers/strip_stat_provider.gd")
const FpsStatProvider = preload("providers/fps_stat_provider.gd")
const UnitStatProvider = preload("providers/unit_stat_provider.gd")
const UnitgraphStatProvider = preload("providers/unitgraph_stat_provider.gd")
const RhiStatProvider = preload("providers/rhi_stat_provider.gd")
const PsoStatProvider = preload("providers/pso_stat_provider.gd")
const MemoryStatProvider = preload("providers/memory_stat_provider.gd")
const PhysicsStatProvider = preload("providers/physics_stat_provider.gd")
const ScopesStatProvider = preload("providers/scopes_stat_provider.gd")

const StatHudPainter = preload("overlay/stat_hud_painter.gd")
const StatConsoleBar = preload("overlay/stat_console_bar.gd")

const DISPLAY_REFRESH_INTERVAL: float = 0.16
const PRESETS: Array = [
	[],
	[&"strip"],
	[&"strip", &"fps", &"unit"],
	[&"strip", &"fps", &"unit", &"unitgraph", &"rhi", &"pso", &"memory"],
]

var _registry: RefCounted = StatRegistry.new()
var _screen_feed: RefCounted = StatScreenFeed.new()
var _scope_profiler: RefCounted = StatScopeProfiler.new()
var _analyzer: RefCounted = StatDiagnosticAnalyzer.new()
var _router: RefCounted = null
var _unit_provider: RefCounted = null

var _canvas_layer: CanvasLayer = null
var _painter: Control = null
var _console_bar: Control = null

var _last_frame_usec: int = 0
var _display_accum: float = DISPLAY_REFRESH_INTERVAL
var _preset_idx: int = 0
var _sample_tick: int = 0
var _current_viewmode: StringName = &"lit"
var _gpu_measure_enabled: bool = false
var _was_need_gpu: bool = false
var _was_any_stats: bool = false
var _active_touches: Dictionary = {}
var _touch_combo_fired: bool = false
var _pso_event_buf: PackedByteArray = PackedByteArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_pso_event_buf.resize(StatDiagnosticAnalyzer.GRAPH_CAPACITY)
	_pso_event_buf.fill(0)
	_router = StatCommandRouter.new(self)
	_register_builtin_providers()
	_build_overlay()
	RenderingServer.set_debug_generate_wireframes(true)
	_last_frame_usec = Time.get_ticks_usec()
	_sync_runtime_state(true)


func _exit_tree() -> void:
	_set_gpu_timing_enabled(false)
	if _scope_profiler != null:
		_scope_profiler.unregister_monitors()


func _process(delta: float) -> void:
	var now_usec: int = Time.get_ticks_usec()
	var raw_ms: float = float(maxi(1, now_usec - _last_frame_usec)) * 0.001 if _last_frame_usec > 0 else delta * 1000.0
	_last_frame_usec = now_usec
	_sample_tick += 1

	var vp: Viewport = get_viewport()
	var vp_rid: RID = vp.get_viewport_rid() if vp != null else RID()
	var ctx: Dictionary = {
		"frame_ms": raw_ms,
		"sample_tick": _sample_tick,
		"viewport_rid": vp_rid,
		"registry": _registry,
		"scope_profiler": _scope_profiler,
		"analyzer": _analyzer,
	}

	var active_list: Array[PerfStatProvider] = _registry.get_active_providers()
	for provider: PerfStatProvider in active_list:
		provider.sample(ctx)

	_analyzer.update(delta, ctx, _unit_provider)

	var feed_alive: bool = _screen_feed.tick(delta)
	_display_accum += delta
	var graph_active: bool = _registry.is_active(&"unitgraph")

	if _display_accum >= DISPLAY_REFRESH_INTERVAL or graph_active or feed_alive:
		if _display_accum >= DISPLAY_REFRESH_INTERVAL:
			_display_accum = 0.0
		_push_painter_snapshot(ctx, active_list, graph_active)

	# 等待全部统计卡片完成当帧数值格式化后再清零作用域累加器，防止同帧调用计数归零丢失
	_scope_profiler.end_frame()
	_sync_runtime_state(false)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo:
			if ke.keycode == KEY_QUOTELEFT:
				toggle_console()
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_F3:
				cycle_preset()
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_F4:
				toggle(&"unitgraph")
				get_viewport().set_input_as_handled()
			elif ke.keycode == KEY_F5:
				toggle_quick_bar()
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch:
		var te: InputEventScreenTouch = event as InputEventScreenTouch
		if te.pressed:
			_active_touches[te.index] = true
			if _active_touches.size() >= 3 and not _touch_combo_fired:
				_touch_combo_fired = true
				toggle_quick_bar()
		else:
			_active_touches.erase(te.index)
			if _active_touches.is_empty():
				_touch_combo_fired = false


## 解析执行类 Unreal 调试指令并同步运行时状态
func exec(command: String) -> String:
	var msg: String = _router.execute(command)
	_sync_runtime_state(true)
	return msg


## 翻转指定指标组开关状态并立即刷新覆盖层可见性
func toggle(group_id: StringName) -> bool:
	var state: bool = _registry.toggle(group_id)
	_sync_runtime_state(true)
	return state


## 显式启用或停用指定指标组并同步调整 GPU 时间戳查询状态
func set_group(group_id: StringName, enabled: bool) -> void:
	if _registry.set_active(group_id, enabled):
		_sync_runtime_state(true)


## 批量启用或关闭全部已注册指标组
func set_all_groups(enabled: bool) -> void:
	_registry.set_all(enabled)
	_sync_runtime_state(true)


## 查询目标指标组是否已在注册表中就绪
func has_group(group_id: StringName) -> bool:
	return _registry.has_group(group_id)


## 查询目标指标组当前是否处于采样绘制状态
func is_group_active(group_id: StringName) -> bool:
	return _registry.is_active(group_id)


## 按四档渐进预设依次轮换监控层级
func cycle_preset() -> void:
	_preset_idx = (_preset_idx + 1) % PRESETS.size()
	_registry.set_all(false)
	var target: Array = PRESETS[_preset_idx] as Array
	for gid_v: Variant in target:
		_registry.set_active(gid_v as StringName, true)
	_sync_runtime_state(true)


## 运行时切换当前根视口渲染调试视图模式并更新按钮高亮
func set_viewmode(mode_name: StringName) -> bool:
	var enum_val: int = _router.resolve_viewmode_enum(mode_name)
	if enum_val < 0:
		return false
	var vp: Viewport = get_viewport()
	if vp == null:
		return false
	vp.debug_draw = enum_val as Viewport.DebugDraw
	_current_viewmode = StringName(String(mode_name).strip_edges().to_lower())
	if _console_bar != null:
		_console_bar.sync_quick_buttons(_registry, _current_viewmode)
	return true


## 调整叠加绘制画布与字体排版整体缩放倍率
func set_hud_scale(p_scale: float) -> void:
	if _painter != null:
		_painter.set_hud_scale(p_scale)


## 向左上角消息区写入调试文本并唤醒叠加画布
func print_screen(
	text: String,
	color: Color = Color(0.92, 0.96, 1.0),
	ttl: float = 3.0,
	slot_key: StringName = &""
) -> void:
	_screen_feed.push(text, color, ttl, slot_key)
	_sync_runtime_state(true)


## 清空全部屏幕调试消息、卡顿锁存与作用域历史计时并重算休眠状态
func clear_screen() -> void:
	_screen_feed.clear()
	_scope_profiler.clear()
	_analyzer.clear_hitch()
	_sync_runtime_state(true)


## 开始指定作用域的微秒耗时计量
func begin_scope(scope_id: StringName) -> void:
	_scope_profiler.begin_scope(scope_id)


## 结束指定作用域计量并返回当次毫秒耗时
func end_scope(scope_id: StringName) -> float:
	return _scope_profiler.end_scope(scope_id)


## 动态注册外部自定义 PerfStatProvider 实例并立即刷新交互栏按钮
func register_provider(provider: PerfStatProvider) -> void:
	_registry.register(provider)
	_sync_runtime_state(true)


## 开关底部交互式指令输入条并自动抢占或释放输入焦点
func toggle_console() -> void:
	if _console_bar == null:
		return
	var next_open: bool = not _console_bar.is_console_open()
	_console_bar.set_console_open(next_open)
	_sync_runtime_state(true)


## 开关底部快捷开关及渲染视图切换区并同步高亮状态
func toggle_quick_bar() -> void:
	if _console_bar == null:
		return
	var next_open: bool = not _console_bar.is_quick_bar_open()
	_console_bar.set_quick_bar_open(next_open)
	_console_bar.sync_quick_buttons(_registry, _current_viewmode)
	_sync_runtime_state(true)


## 查询当前是否已开启底层视口 GPU 时间戳查询
func is_gpu_timing_enabled() -> bool:
	return _gpu_measure_enabled


## 查询叠加渲染宿主画布当前是否处于显示状态
func is_overlay_visible() -> bool:
	return _canvas_layer != null and _canvas_layer.visible


func _register_builtin_providers() -> void:
	_unit_provider = UnitStatProvider.new()
	_registry.register(StripStatProvider.new(_unit_provider))
	_registry.register(FpsStatProvider.new())
	_registry.register(_unit_provider)
	_registry.register(UnitgraphStatProvider.new(_unit_provider))
	_registry.register(RhiStatProvider.new())
	_registry.register(PsoStatProvider.new())
	_registry.register(MemoryStatProvider.new())
	_registry.register(PhysicsStatProvider.new())
	_registry.register(ScopesStatProvider.new())


func _build_overlay() -> void:
	_canvas_layer = CanvasLayer.new()
	_canvas_layer.layer = 128
	_canvas_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	_canvas_layer.visible = false
	add_child(_canvas_layer)

	_painter = StatHudPainter.new()
	_canvas_layer.add_child(_painter)

	_console_bar = StatConsoleBar.new()
	_console_bar.bind_router(_router)
	_console_bar.command_submitted.connect(_on_console_command)
	_console_bar.group_toggled.connect(func(gid: StringName) -> void: toggle(gid))
	_console_bar.viewmode_selected.connect(func(mode: StringName) -> void:
		set_viewmode(mode)
		_sync_runtime_state(true)
	)
	_console_bar.clear_requested.connect(clear_screen)
	_console_bar.closed.connect(func() -> void: _sync_runtime_state(true))
	_console_bar.layout_changed.connect(_on_console_layout_changed)
	_canvas_layer.add_child(_console_bar)


func _on_console_command(raw_command: String) -> void:
	var feedback: String = exec(raw_command)
	if not feedback.is_empty():
		print_screen(feedback, Color(0.55, 0.88, 1.0), 2.5, &"perf_cmd_feedback")


func _on_console_layout_changed() -> void:
	var ctx: Dictionary = _build_snapshot_context()
	_push_painter_snapshot(ctx, _registry.get_active_providers(), _registry.is_active(&"unitgraph"))


func _sync_runtime_state(immediate_redraw: bool) -> void:
	var need_gpu: bool = _registry.any_requires_gpu_timing()
	_set_gpu_timing_enabled(need_gpu)

	var any_stats: bool = _registry.any_active()
	if _was_need_gpu and not need_gpu:
		if _unit_provider != null:
			_unit_provider.reset()
		if _analyzer != null:
			_analyzer.reset()
	elif _was_any_stats and not any_stats and _analyzer != null:
		_analyzer.reset()
	_was_need_gpu = need_gpu
	_was_any_stats = any_stats

	var any_msgs: bool = _screen_feed.has_entries()
	var interactive_open: bool = _console_bar != null and (_console_bar.is_console_open() or _console_bar.is_quick_bar_open())
	var need_process: bool = any_stats or any_msgs

	# 无活跃指标与屏幕消息时停帧休眠并复位帧计时起点，确保闲置零 CPU 开销且唤醒首帧不跳变
	set_process(need_process)
	if not need_process:
		_last_frame_usec = 0

	if _canvas_layer != null:
		_canvas_layer.visible = need_process or interactive_open
	if _console_bar != null:
		_console_bar.sync_quick_buttons(_registry, _current_viewmode)

	if immediate_redraw:
		_display_accum = DISPLAY_REFRESH_INTERVAL
		_push_painter_snapshot(_build_snapshot_context(), _registry.get_active_providers(), _registry.is_active(&"unitgraph"))


func _build_snapshot_context() -> Dictionary:
	var vp: Viewport = get_viewport()
	return {
		"frame_ms": 0.0,
		"sample_tick": _sample_tick,
		"viewport_rid": vp.get_viewport_rid() if vp != null else RID(),
		"registry": _registry,
		"scope_profiler": _scope_profiler,
		"analyzer": _analyzer,
	}


func _push_painter_snapshot(ctx: Dictionary, active_list: Array[PerfStatProvider], graph_active: bool) -> void:
	if _painter == null:
		return
	var cards: Array[Dictionary] = []
	for provider: PerfStatProvider in active_list:
		var rows: Array[Dictionary] = provider.build_rows(ctx)
		if not rows.is_empty():
			cards.append({
				"title": provider.get_title(),
				"rows": rows,
				"headers": provider.get_column_headers(),
				"badge": provider.get_card_badge(ctx),
				"visual": provider.get_card_visual(ctx),
			})

	var series: Dictionary = _unit_provider.get_graph_series() if (graph_active and _unit_provider != null) else {}
	var strip_state: Dictionary = _analyzer.build_strip_snapshot(_unit_provider) if _registry.is_active(&"strip") else {}
	var pso_events := PackedByteArray()
	if graph_active:
		var pso_count: int = _analyzer.copy_pso_events(_pso_event_buf)
		if pso_count > 0:
			pso_events = _pso_event_buf.slice(0, pso_count)
	var bottom_reserve: float = _console_bar.get_reserved_bottom_height() if _console_bar != null else 0.0
	_painter.set_render_state(cards, _screen_feed.get_visible_entries(), graph_active, series, strip_state, pso_events, bottom_reserve)


func _set_gpu_timing_enabled(enabled: bool) -> void:
	if _gpu_measure_enabled == enabled:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	_gpu_measure_enabled = enabled
	RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), enabled)
