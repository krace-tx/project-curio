extends Control

## 底部统一玻璃交互抽屉，集成动态指标开关行、渲染视图一键切换行与控制台输入栏

signal command_submitted(raw_command: String)
signal group_toggled(group_id: StringName)
signal viewmode_selected(mode_name: StringName)
signal clear_requested
signal closed
signal layout_changed

## 运行时视口调试渲染视图一键切换按钮映射
const VIEWMODE_BUTTONS: Array[Dictionary] = [
	# 恢复正常完整光照、阴影与后处理渲染
	{"id": &"lit", "label": "Lit"},
	# 网格线框模式，查看模型拓扑面数密度与 LOD 切换
	{"id": &"wireframe", "label": "Wire"},
	# 过度绘制热度图，高亮半透明叠层与片元填充开销
	{"id": &"overdraw", "label": "Over"},
	# 无光照基础贴图模式，隔离材质几何与光照计算开销
	{"id": &"unshaded", "label": "Unsh"},
	# 纯光照贡献视图，查看实时光源覆盖范围与叠加衰减
	{"id": &"lighting", "label": "Lite"},
	# 世界法线缓冲区视图，检查法线贴图与模型朝向
	{"id": &"normal", "label": "Norm"},
]

var _router: RefCounted = null
var _dock_panel: PanelContainer = null
var _quick_row: HFlowContainer = null
var _view_row: HBoxContainer = null
var _console_row: HBoxContainer = null
var _input: LineEdit = null

var _quick_open: bool = false
var _console_open: bool = false
var _quick_buttons: Dictionary = {}
var _quick_order: Array[StringName] = []
var _clear_btn: Button = null
var _view_buttons: Dictionary = {}

var _sb_btn_off: StyleBoxFlat = null
var _sb_btn_on: StyleBoxFlat = null

var _history: Array[String] = []
var _history_idx: int = -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sb_btn_off = _make_button_style(Color(0.08, 0.11, 0.16, 0.85), Color(0.20, 0.28, 0.38, 0.80))
	_sb_btn_on = _make_button_style(Color(0.10, 0.28, 0.24, 0.92), Color(0.35, 0.88, 0.62, 0.95))
	_build_dock_panel()


## 绑定指令路由器用于处理输入栏 Tab 自动补全
func bind_router(p_router: RefCounted) -> void:
	_router = p_router


## 查询底部命令行输入框当前是否开启
func is_console_open() -> bool:
	return _console_open


## 查询快捷开关及视图控制区当前是否开启
func is_quick_bar_open() -> bool:
	return _quick_open


## 切换底部命令行开关并在呼出时清理残留输入并抓取键盘焦点
func set_console_open(open: bool) -> void:
	_console_open = open
	_sync_dock_visibility()
	if _input == null:
		return
	if open:
		_input.clear()
		_input.grab_focus()
		_history_idx = _history.size()
	else:
		_input.release_focus()


## 显示或隐藏底部快捷开关区与视图模式按钮行
func set_quick_bar_open(open: bool) -> void:
	_quick_open = open
	_sync_dock_visibility()


## 返回当前底部交互抽屉占据的底部安全避让高度，关闭时返回 0
func get_reserved_bottom_height() -> float:
	if _dock_panel == null or not _dock_panel.visible:
		return 0.0
	var h: float = maxf(_dock_panel.size.y, _dock_panel.get_combined_minimum_size().y)
	if h <= 0.0:
		return 0.0
	return h + 22.0


## 依据注册表动态同步全部内置及扩展指标组按钮与当前激活视图按钮高亮
func sync_quick_buttons(registry: RefCounted, active_viewmode: StringName = &"lit") -> void:
	if registry != null:
		var ids: Array[StringName] = registry.get_group_ids()
		if ids != _quick_order:
			_rebuild_quick_buttons(registry, ids)
		for gid: StringName in _quick_order:
			var btn: Button = _quick_buttons.get(gid, null) as Button
			if btn != null:
				var on: bool = registry.is_active(gid)
				btn.set_pressed_no_signal(on)
				_apply_button_visual(btn, on)

	for mode_id_v: Variant in _view_buttons.keys():
		var mode_id: StringName = mode_id_v as StringName
		var vbtn: Button = _view_buttons[mode_id] as Button
		if vbtn != null:
			var is_cur: bool = (mode_id == active_viewmode)
			vbtn.set_pressed_no_signal(is_cur)
			_apply_button_visual(vbtn, is_cur)


func _build_dock_panel() -> void:
	_dock_panel = PanelContainer.new()
	_dock_panel.visible = false
	_dock_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_dock_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dock_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_dock_panel.offset_left = 14.0
	_dock_panel.offset_right = -14.0
	_dock_panel.offset_top = -14.0
	_dock_panel.offset_bottom = -14.0
	_dock_panel.add_theme_stylebox_override("panel", _make_panel_style())
	_dock_panel.resized.connect(func() -> void:
		if _dock_panel.visible:
			layout_changed.emit()
	)
	add_child(_dock_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_dock_panel.add_child(vbox)

	_quick_row = HFlowContainer.new()
	_quick_row.visible = false
	_quick_row.add_theme_constant_override("h_separation", 6)
	_quick_row.add_theme_constant_override("v_separation", 4)
	vbox.add_child(_quick_row)

	_clear_btn = _create_action_button("Clear", false)
	_clear_btn.pressed.connect(func() -> void: clear_requested.emit())
	_quick_row.add_child(_clear_btn)

	_view_row = HBoxContainer.new()
	_view_row.visible = false
	_view_row.add_theme_constant_override("separation", 6)
	vbox.add_child(_view_row)

	var view_lbl := Label.new()
	view_lbl.text = "View"
	view_lbl.add_theme_color_override("font_color", Color(0.58, 0.68, 0.80))
	_view_row.add_child(view_lbl)

	for spec: Dictionary in VIEWMODE_BUTTONS:
		var mode_id: StringName = spec["id"] as StringName
		var btn: Button = _create_action_button(str(spec["label"]), true)
		btn.pressed.connect(func() -> void: viewmode_selected.emit(mode_id))
		_view_row.add_child(btn)
		_view_buttons[mode_id] = btn

	_console_row = HBoxContainer.new()
	_console_row.visible = false
	_console_row.add_theme_constant_override("separation", 8)
	vbox.add_child(_console_row)

	var prompt := Label.new()
	prompt.text = ">"
	prompt.add_theme_color_override("font_color", Color(0.28, 0.78, 0.98))
	_console_row.add_child(prompt)

	_input = LineEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.flat = true
	_input.placeholder_text = "stat strip"
	_input.text_submitted.connect(_on_text_submitted)
	_input.gui_input.connect(_on_input_gui_event)
	_console_row.add_child(_input)


func _rebuild_quick_buttons(registry: RefCounted, ids: Array[StringName]) -> void:
	for child: Node in _quick_row.get_children():
		if child != _clear_btn:
			_quick_row.remove_child(child)
			child.queue_free()
	_quick_buttons.clear()
	_quick_order = ids.duplicate()

	for gid: StringName in _quick_order:
		var provider: PerfStatProvider = registry.get_provider(gid)
		var label_text: String = provider.get_short_label() if provider != null else String(gid).to_upper()
		var btn: Button = _create_action_button(label_text, true)
		btn.pressed.connect(func() -> void: group_toggled.emit(gid))
		_quick_row.add_child(btn)
		_quick_buttons[gid] = btn

	if _clear_btn != null and _clear_btn.get_parent() == _quick_row:
		_quick_row.move_child(_clear_btn, _quick_row.get_child_count() - 1)


func _create_action_button(label_text: String, toggle: bool) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.toggle_mode = toggle
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(54, 26)
	_apply_button_visual(btn, false)
	return btn


func _apply_button_visual(btn: Button, active: bool) -> void:
	var sb: StyleBoxFlat = _sb_btn_on if active else _sb_btn_off
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", sb)
	btn.add_theme_stylebox_override("pressed", sb)
	var font_col: Color = Color(0.45, 0.94, 0.72) if active else Color(0.76, 0.82, 0.90)
	btn.add_theme_color_override("font_color", font_col)
	btn.add_theme_color_override("font_pressed_color", font_col)
	btn.add_theme_color_override("font_hover_color", Color(0.92, 0.96, 1.0))


func _sync_dock_visibility() -> void:
	if _quick_row != null:
		_quick_row.visible = _quick_open
	if _view_row != null:
		_view_row.visible = _quick_open
	if _console_row != null:
		_console_row.visible = _console_open
	if _dock_panel != null:
		_dock_panel.visible = _quick_open or _console_open
		_dock_panel.reset_size()


func _on_text_submitted(raw_text: String) -> void:
	var cmd: String = raw_text.strip_edges()
	if not cmd.is_empty():
		if _history.is_empty() or _history[_history.size() - 1] != cmd:
			_history.append(cmd)
		command_submitted.emit(cmd)
	if not Input.is_key_pressed(KEY_SHIFT):
		set_console_open(false)
		closed.emit()
	else:
		_input.clear()
		_history_idx = _history.size()


func _on_input_gui_event(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event as InputEventKey
	if not ke.pressed:
		return

	if ke.keycode == KEY_ESCAPE or ke.keycode == KEY_QUOTELEFT:
		set_console_open(false)
		closed.emit()
		get_viewport().set_input_as_handled()
	elif ke.keycode == KEY_TAB and _router != null:
		var completed: String = _router.complete(_input.text)
		_input.text = completed
		_input.caret_column = completed.length()
		get_viewport().set_input_as_handled()
	elif ke.keycode == KEY_UP and not _history.is_empty():
		_history_idx = maxi(0, _history_idx - 1)
		_input.text = _history[_history_idx]
		_input.caret_column = _input.text.length()
		get_viewport().set_input_as_handled()
	elif ke.keycode == KEY_DOWN and not _history.is_empty():
		_history_idx = mini(_history.size(), _history_idx + 1)
		_input.text = _history[_history_idx] if _history_idx < _history.size() else ""
		_input.caret_column = _input.text.length()
		get_viewport().set_input_as_handled()


func _make_button_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.set_content_margin_all(4)
	return sb


func _make_panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.08, 0.12, 0.90)
	sb.border_color = Color(0.22, 0.42, 0.62, 0.92)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(8)
	return sb
