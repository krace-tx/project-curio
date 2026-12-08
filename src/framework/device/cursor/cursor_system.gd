class_name CursorSystem
extends Node

## 全局鼠标指针状态栈裁决、高分屏硬件光标缩放与窗口锁边公开门面服务。
##
## 定位：归属 framework/device/cursor，统一协调五层交互优先级光标裁决、软硬件指针互斥驱动、手柄自动隐藏与战斗锁边自愈。
## 核心流程：每帧经 CursorStateResolver 裁决当前形状与按压态 -> 计算高分屏缩放系数驱动 CursorPointerDriver -> 联动焦点与暂停安全释放锁边。
## 依赖边界：仅依赖 CursorStateResolver、CursorPointerDriver、CursorThemeConfig、CursorShapeType、DisplaySystem、BaseInputSystem、BaseFrameworkLogger 与 Result。

#region Signals
## 最终生效的光标形状或按压态发生变更时触发。
@warning_ignore("unused_signal")
signal cursor_shape_changed(new_shape: int, is_pressed: bool)
## 光标可见性随键鼠与手柄切换发生变更时触发。
@warning_ignore("unused_signal")
signal cursor_visibility_changed(visible: bool)
#endregion

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"cursor"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"display", &"input", &"logger"]
#endregion

#region Dependencies & State
var _display_service: DisplaySystem = null
var _input_service: BaseInputSystem = null
var _logger: BaseFrameworkLogger = null

var _resolver: CursorStateResolver = CursorStateResolver.new()
var _pointer_driver: CursorPointerDriver = null
var _fallback_layer: CanvasLayer = null

var _confined_requested: bool = false
var _cursor_visible: bool = true
var _is_app_paused: bool = false
var _is_window_focused: bool = true
var _is_left_pressed: bool = false
var _device_type: int = InputDeviceType.Type.KEYBOARD_MOUSE

var _active_shape: int = CursorShapeType.Shape.DEFAULT
var _active_pressed: bool = false
var _active_layer_tag: String = "L1_DEFAULT"
#endregion


#region Lifecycle
func _init(
	display_service: DisplaySystem = null,
	input_service: BaseInputSystem = null,
	logger: BaseFrameworkLogger = null
) -> void:
	_display_service = display_service
	_input_service = input_service
	_logger = logger


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_mount_pointer_driver()
	_bind_bus_signals()
	_evaluate_and_apply(true)


## 初始化指针驱动节点、绑定全局信号并执行首次光标裁决。
func initialize() -> Result:
	_mount_pointer_driver()
	_bind_bus_signals()
	_evaluate_and_apply(true)
	_log_info("CursorSystem initialized.")
	return Result.ok()


## 解绑全局事件并销毁指针驱动与兜底画布节点。
func dispose() -> void:
	_unbind_bus_signals()
	_resolver.clear_overrides()
	if is_instance_valid(_pointer_driver):
		_pointer_driver.queue_free()
		_pointer_driver = null
	if is_instance_valid(_fallback_layer):
		_fallback_layer.queue_free()
		_fallback_layer = null
	if is_inside_tree():
		queue_free()


func _process(_delta: float) -> void:
	_evaluate_and_apply(false)


func _input(event: InputEvent) -> void:
	if not _cursor_visible:
		return
	if event is InputEventMouseMotion:
		if _pointer_driver != null:
			_pointer_driver.update_cursor_position(_get_canvas_mouse_pos())
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_is_left_pressed = mb.pressed
			if _pointer_driver != null:
				_pointer_driver.update_cursor_position(_get_canvas_mouse_pos())
			_evaluate_and_apply(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_ENTER and _pointer_driver != null:
		_pointer_driver.set_window_inside(true)
	elif what == NOTIFICATION_WM_MOUSE_EXIT and _pointer_driver != null:
		_pointer_driver.set_window_inside(false)
#endregion


#region Theme & Mode Configuration
## 应用自定义光标主题资源，传 null 时恢复操作系统原生默认光标。
func set_theme(theme: CursorThemeConfig) -> void:
	if _pointer_driver != null:
		_pointer_driver.set_theme(theme)
	_evaluate_and_apply(true)


## 获取当前生效的光标主题资源。
func get_theme() -> CursorThemeConfig:
	return _pointer_driver.get_theme() if _pointer_driver != null else null


## 设置局内玩法上下文下的基准光标形状。
func set_gameplay_cursor(shape: int) -> void:
	_resolver.set_gameplay_cursor(shape)
	_evaluate_and_apply(false)


## 获取局内玩法上下文下的基准光标形状。
func get_gameplay_cursor() -> int:
	return _resolver.get_gameplay_cursor()


## 设置是否全局偏好使用顶层画布软件光标模式。
func set_software_cursor_preferred(preferred: bool) -> void:
	if _pointer_driver != null:
		_pointer_driver.set_software_preferred(preferred)
	_evaluate_and_apply(true)


## 查询当前是否正在使用软件光标渲染指针。
func is_using_software_cursor() -> bool:
	return _pointer_driver.is_using_software() if _pointer_driver != null else false
#endregion


#region Five-Layer Interaction Switching
## 压入高优先级强锁光标覆盖。
func push_override(token: StringName, shape: int, priority: int = 100) -> void:
	_resolver.push_override(token, shape, priority)
	_evaluate_and_apply(false)


## 弹出指定令牌的强锁光标覆盖。
func pop_override(token: StringName) -> void:
	_resolver.pop_override(token)
	_evaluate_and_apply(false)


## 清空全部强锁光标覆盖栈。
func clear_overrides() -> void:
	_resolver.clear_overrides()
	_evaluate_and_apply(false)


## 为指定界面控件声明式绑定专属悬停与按压光标形状。
func bind_control(control: Control, hover_shape: int, pressed_shape: int = -1) -> void:
	_resolver.bind_control(control, hover_shape, pressed_shape)
	_evaluate_and_apply(false)


## 解除指定界面控件的光标形状绑定。
func unbind_control(control: Control) -> void:
	_resolver.unbind_control(control)
	_evaluate_and_apply(false)


## 为具备鼠标进出信号的世界节点自动绑定悬停光标生命周期。
func bind_hover_node(node: Node, hover_shape: int, priority: int = 0) -> void:
	if not is_instance_valid(node):
		return
	var node_id := node.get_instance_id()
	var on_enter := func() -> void:
		set_world_hover(node_id, hover_shape, priority)
	var on_exit := func() -> void:
		clear_world_hover(node_id)

	if node.has_signal("mouse_entered") and not node.is_connected("mouse_entered", on_enter):
		node.connect("mouse_entered", on_enter)
	if node.has_signal("mouse_exited") and not node.is_connected("mouse_exited", on_exit):
		node.connect("mouse_exited", on_exit)
	if not node.tree_exiting.is_connected(on_exit):
		node.tree_exiting.connect(on_exit, CONNECT_ONE_SHOT)


## 登记世界物体悬停光标请求。
func set_world_hover(source_id: Variant, shape: int, priority: int = 0) -> void:
	_resolver.set_world_hover(source_id, shape, priority)
	_evaluate_and_apply(false)


## 清除指定来源的世界物体悬停光标请求。
func clear_world_hover(source_id: Variant) -> void:
	_resolver.clear_world_hover(source_id)
	_evaluate_and_apply(false)


## 触发软件指针准星的缩放回弹脉冲。
func pulse(scale_kick: float = 1.35, duration: float = 0.12) -> void:
	if _pointer_driver != null:
		_pointer_driver.pulse(scale_kick, duration)
#endregion


#region Confinement, Visibility & Diagnostics
## 设置是否在局内激活态下将鼠标限制在游戏窗口边界内。
func set_confined(confined: bool) -> void:
	if _confined_requested == confined:
		return
	_confined_requested = confined
	_sync_visibility_and_confinement()


## 查询当前是否请求了鼠标窗口边界限制。
func is_confined() -> bool:
	return _confined_requested


## 查询当前光标是否可见。
func is_cursor_visible() -> bool:
	return _cursor_visible


## 获取当前裁决生效的光标形状枚举值。
func get_current_shape() -> int:
	return _active_shape


## 查询当前光标是否处于左键按压态。
func is_pressed_state() -> bool:
	return _active_pressed


## 获取光标子系统运行时诊断快照字典。
func get_diagnostics() -> Dictionary:
	return {
		"current_shape": String(CursorShapeType.to_string_name(_active_shape)),
		"is_pressed": _active_pressed,
		"winning_layer": _active_layer_tag,
		"visible": _cursor_visible,
		"using_software_cursor": is_using_software_cursor(),
		"confined_requested": _confined_requested,
		"override_count": _resolver.get_override_count(),
		"world_hover_count": _resolver.get_world_hover_count(),
	}
#endregion


#region Internal Evaluation & Synergy
func _mount_pointer_driver() -> void:
	if _pointer_driver != null:
		return
	var target_layer: CanvasLayer = null
	if _display_service != null:
		target_layer = _display_service.get_layer(DisplaySystem.Layer.CURSOR)
	if target_layer == null:
		if _fallback_layer == null:
			_fallback_layer = CanvasLayer.new()
			_fallback_layer.layer = DisplaySystem.Layer.CURSOR
			_fallback_layer.name = "CursorFallbackLayer"
			add_child(_fallback_layer)
		target_layer = _fallback_layer

	_pointer_driver = CursorPointerDriver.new()
	_pointer_driver.name = "CursorPointerDriver"
	target_layer.add_child(_pointer_driver)


func _evaluate_and_apply(force: bool) -> void:
	if _pointer_driver == null:
		return
	var vp := get_viewport()
	var hovered_ctrl: Control = vp.gui_get_hovered_control() if vp != null else null
	var input_ctx: int = (
		_input_service.get_active_context()
		if _input_service != null
		else InputContextType.Context.GAMEPLAY
	)

	var eval_res := _resolver.evaluate(hovered_ctrl, input_ctx, _is_left_pressed)
	var new_shape: int = int(eval_res["shape"])
	var new_pressed: bool = bool(eval_res["is_pressed"])
	_active_layer_tag = str(eval_res["layer"])

	var changed := (new_shape != _active_shape or new_pressed != _active_pressed)
	_active_shape = new_shape
	_active_pressed = new_pressed

	_sync_visibility_and_confinement()
	var dpi_scale := _compute_dpi_scale()
	_pointer_driver.apply_state(_active_shape, _active_pressed, dpi_scale)
	if not force and changed:
		cursor_shape_changed.emit(_active_shape, _active_pressed)
	elif force and changed:
		cursor_shape_changed.emit(_active_shape, _active_pressed)


func _sync_visibility_and_confinement() -> void:
	if _input_service != null and _input_service.current_device == InputDeviceType.Type.JOYPAD:
		_device_type = InputDeviceType.Type.JOYPAD
	var is_joypad := (_device_type == InputDeviceType.Type.JOYPAD)
	var new_visible := not is_joypad and not OS.has_feature("mobile")
	var vis_changed := (new_visible != _cursor_visible)
	_cursor_visible = new_visible

	var in_gameplay := (
		_input_service == null
		or _input_service.get_active_context() == InputContextType.Context.GAMEPLAY
	)
	var effective_confined := _confined_requested and in_gameplay and _is_window_focused and not _is_app_paused and _cursor_visible

	if _pointer_driver != null:
		_pointer_driver.apply_visibility_and_confinement(_cursor_visible, effective_confined)
	if vis_changed:
		cursor_visibility_changed.emit(_cursor_visible)


func _compute_dpi_scale() -> float:
	if _display_service == null:
		return 1.0
	var win_sz := Vector2(_display_service.get_resolution())
	var design_sz := _display_service.get_design_size()
	if win_sz.x <= 0.0 or win_sz.y <= 0.0 or design_sz.x <= 0.0 or design_sz.y <= 0.0:
		return 1.0
	return clampf(minf(win_sz.x / design_sz.x, win_sz.y / design_sz.y), 0.5, 4.0)


func _get_canvas_mouse_pos() -> Vector2:
	var vp := get_viewport()
	return vp.get_mouse_position() if vp != null else Vector2.ZERO


func _bind_bus_signals() -> void:
	if EventBus == null:
		return
	if not EventBus.input_device_changed.is_connected(_on_input_device_changed):
		EventBus.input_device_changed.connect(_on_input_device_changed)
	if not EventBus.app_paused.is_connected(_on_app_paused):
		EventBus.app_paused.connect(_on_app_paused)
	if not EventBus.app_resumed.is_connected(_on_app_resumed):
		EventBus.app_resumed.connect(_on_app_resumed)
	if not EventBus.window_focus_changed.is_connected(_on_window_focus_changed):
		EventBus.window_focus_changed.connect(_on_window_focus_changed)


func _unbind_bus_signals() -> void:
	if EventBus == null:
		return
	if EventBus.input_device_changed.is_connected(_on_input_device_changed):
		EventBus.input_device_changed.disconnect(_on_input_device_changed)
	if EventBus.app_paused.is_connected(_on_app_paused):
		EventBus.app_paused.disconnect(_on_app_paused)
	if EventBus.app_resumed.is_connected(_on_app_resumed):
		EventBus.app_resumed.disconnect(_on_app_resumed)
	if EventBus.window_focus_changed.is_connected(_on_window_focus_changed):
		EventBus.window_focus_changed.disconnect(_on_window_focus_changed)


func _on_input_device_changed(device_type: int, _joy_brand: int) -> void:
	_device_type = device_type
	_sync_visibility_and_confinement()


func _on_app_paused() -> void:
	_is_app_paused = true
	_is_left_pressed = false
	_sync_visibility_and_confinement()


func _on_app_resumed() -> void:
	_is_app_paused = false
	_sync_visibility_and_confinement()


func _on_window_focus_changed(focused: bool) -> void:
	_is_window_focused = focused
	if not focused:
		_is_left_pressed = false
	_sync_visibility_and_confinement()


func _log_info(msg: String) -> void:
	if _logger != null:
		_logger.info("Cursor", msg)
	else:
		RawLog.write(LogLevel.INFO, "Cursor", msg)
#endregion
