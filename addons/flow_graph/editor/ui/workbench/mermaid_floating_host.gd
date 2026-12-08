@tool
extends RefCounted

## FlowGraph 工作台独立浮动窗口与底部面板无损切换宿主。
##
## 定位：支持将底部面板中的工作台一键提取为独立原生系统窗口，或无损嵌回底部停靠容器。
## 核心流程：setup 挂载工作台与占位页 -> set_floating 在独立 Window 与底部宿主间执行 reparent -> 保持运行态遥测与编辑草稿不丢失。
## 依赖边界：归属 addons/flow_graph/editor/ui/workbench，仅负责宿主容器切换。

const MermaidWorkbench = preload(FlowGraphContracts.SCRIPT_WORKBENCH)
const MermaidThemeService = preload(FlowGraphContracts.SCRIPT_THEME_SERVICE)

var _dock_parent: Control = null
var _window_owner: Node = null
var _workbench: MermaidWorkbench = null
var _floating_window: Window = null
var _placeholder: PanelContainer = null
var _ph_title_lbl: Label = null
var _ph_focus_btn: Button = null
var _ph_dock_btn: Button = null

var _always_on_top: bool = false
var _has_saved_rect: bool = false
var _saved_pos: Vector2i = Vector2i.ZERO
var _saved_size: Vector2i = Vector2i(1360, 820)


#region 初始化与销毁生命周期

## 绑定底部停靠容器、顶层窗口拥有者与工作台实例。
func setup(dock_parent: Control, window_owner: Node, workbench: MermaidWorkbench) -> void:
	_dock_parent = dock_parent
	_window_owner = window_owner
	_workbench = workbench

	if _dock_parent != null and _workbench != null:
		_dock_parent.add_child(_workbench)
		_apply_full_rect_layout(_workbench)
		_workbench.visible = true

		_placeholder = _build_docked_placeholder()
		_placeholder.visible = false
		_dock_parent.add_child(_placeholder)

	if _workbench != null:
		_workbench.float_workbench_toggled.connect(set_floating)
		_workbench.float_topmost_toggled.connect(set_floating_always_on_top)
	FlowEditorI18n.subscribe(self, func(_loc: StringName) -> void: apply_locale())


## 释放浮动窗口与占位节点引用，必要时先将工作台嵌回底部宿主。
func dispose() -> void:
	FlowEditorI18n.unsubscribe(self)
	if is_floating():
		set_floating(false)
	if _placeholder != null:
		_placeholder.queue_free()
		_placeholder = null
	_ph_title_lbl = null
	_ph_focus_btn = null
	_ph_dock_btn = null
	_workbench = null
	_dock_parent = null
	_window_owner = null


## 按当前编辑器语言刷新浮动窗口标题与占位页按钮文案。
func apply_locale() -> void:
	if is_floating():
		_floating_window.title = FlowEditorI18n.t(&"float.win_title")
	if _ph_title_lbl != null:
		_ph_title_lbl.text = FlowEditorI18n.t(&"float.card_title")
	if _ph_focus_btn != null:
		_ph_focus_btn.text = FlowEditorI18n.t(&"float.btn_focus")
	if _ph_dock_btn != null:
		_ph_dock_btn.text = FlowEditorI18n.t(&"float.btn_dock")

#endregion


#region 公开浮动控制与可见性协调

## 返回当前工作台是否处于独立浮动窗口状态。
func is_floating() -> bool:
	return _floating_window != null and is_instance_valid(_floating_window)


## 切换工作台在独立浮动窗口与底部停靠栏之间的挂载形态。
func set_floating(enable: bool) -> void:
	if _workbench == null or _dock_parent == null or _window_owner == null:
		return
	if enable == is_floating():
		if enable:
			focus_floating_window()
		return

	if enable:
		_pop_out_to_window()
	else:
		_dock_back_to_bottom_panel()


## 设置独立浮动窗口是否保持系统级置顶。
func set_floating_always_on_top(enabled: bool) -> void:
	_always_on_top = enabled
	if is_floating():
		_floating_window.always_on_top = enabled


## 唤醒并聚焦当前已打开的独立浮动窗口。
func focus_floating_window() -> void:
	if not is_floating():
		return
	if _floating_window.mode == Window.MODE_MINIMIZED:
		_floating_window.mode = Window.MODE_WINDOWED
	_floating_window.grab_focus()

#endregion


#region 内部热重挂载与占位面板构建

func _pop_out_to_window() -> void:
	var s: float = EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var win := Window.new()
	win.name = "FlowGraphFloatingWindow"
	win.title = FlowEditorI18n.t(&"float.win_title")
	if DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
		win.force_native = true
		win.gui_embed_subwindows = false
	win.transient = false
	win.exclusive = false
	win.min_size = Vector2i(roundi(860.0 * s), roundi(520.0 * s))
	win.always_on_top = _always_on_top

	if _window_owner is Control and (_window_owner as Control).theme != null:
		win.theme = (_window_owner as Control).theme

	if _has_saved_rect:
		win.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
		win.position = _saved_pos
		win.size = _saved_size
	else:
		win.initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
		var target_sz := Vector2i(roundi(float(_saved_size.x) * s), roundi(float(_saved_size.y) * s))
		var usable: Rect2i = DisplayServer.screen_get_usable_rect()
		if usable.size.x > 600 and usable.size.y > 400:
			target_sz.x = mini(target_sz.x, int(float(usable.size.x) * 0.85))
			target_sz.y = mini(target_sz.y, int(float(usable.size.y) * 0.85))
		win.size = target_sz

	win.close_requested.connect(_on_floating_window_close_requested)
	_window_owner.add_child(win)
	win.show()
	_floating_window = win

	_workbench.reparent(win, false)
	_apply_full_rect_layout(_workbench)
	_workbench.visible = true
	_workbench.set_floating_ui_state(true, _always_on_top)

	if _placeholder != null:
		_placeholder.visible = true


func _dock_back_to_bottom_panel() -> void:
	if is_floating():
		if _floating_window.mode == Window.MODE_WINDOWED:
			_saved_pos = _floating_window.position
			_saved_size = _floating_window.size
			_has_saved_rect = true

	_workbench.reparent(_dock_parent, false)
	_apply_full_rect_layout(_workbench)
	_workbench.visible = true
	_workbench.set_floating_ui_state(false, _always_on_top)

	if _placeholder != null:
		_placeholder.visible = false

	if _floating_window != null:
		_floating_window.queue_free()
		_floating_window = null


func _on_floating_window_close_requested() -> void:
	set_floating(false)


static func _apply_full_rect_layout(ctrl: Control) -> void:
	ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	ctrl.offset_left = 0.0
	ctrl.offset_top = 0.0
	ctrl.offset_right = 0.0
	ctrl.offset_bottom = 0.0
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL


func _build_docked_placeholder() -> PanelContainer:
	var s: float = EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var base_fs: int = roundi(14.0 * s)
	if Engine.is_editor_hint():
		var ed_theme: Theme = EditorInterface.get_editor_theme()
		if ed_theme != null and ed_theme.default_font_size > 0:
			base_fs = ed_theme.default_font_size

	var root_panel := PanelContainer.new()
	root_panel.name = "MermaidFloatingPlaceholder"
	_apply_full_rect_layout(root_panel)

	var sb_bg := StyleBoxFlat.new()
	sb_bg.bg_color = MermaidThemeService.tokens().dark2
	root_panel.add_theme_stylebox_override("panel", sb_bg)

	var center := CenterContainer.new()
	_apply_full_rect_layout(center)
	root_panel.add_child(center)

	var card := PanelContainer.new()
	var sb_card := StyleBoxFlat.new()
	sb_card.bg_color = MermaidThemeService.tokens().base
	sb_card.border_color = MermaidThemeService.tokens().dark3
	sb_card.set_border_width_all(maxi(1, roundi(1.0 * s)))
	sb_card.set_corner_radius_all(roundi(8.0 * s))
	sb_card.content_margin_left = roundf(24.0 * s)
	sb_card.content_margin_right = roundf(24.0 * s)
	sb_card.content_margin_top = roundf(18.0 * s)
	sb_card.content_margin_bottom = roundf(18.0 * s)
	card.add_theme_stylebox_override("panel", sb_card)
	center.add_child(card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", roundi(12.0 * s))
	card.add_child(vbox)

	var title_lbl := Label.new()
	title_lbl.text = FlowEditorI18n.t(&"float.card_title")
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.add_theme_font_size_override("font_size", base_fs)
	title_lbl.add_theme_color_override("font_color", MermaidThemeService.tokens().font_strong)
	vbox.add_child(title_lbl)
	_ph_title_lbl = title_lbl

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", roundi(10.0 * s))
	vbox.add_child(btn_row)

	var focus_btn := Button.new()
	focus_btn.text = FlowEditorI18n.t(&"float.btn_focus")
	focus_btn.custom_minimum_size = Vector2(roundf(96.0 * s), roundf(30.0 * s))
	focus_btn.add_theme_font_size_override("font_size", base_fs)
	focus_btn.pressed.connect(focus_floating_window)
	btn_row.add_child(focus_btn)
	_ph_focus_btn = focus_btn

	var dock_btn := Button.new()
	dock_btn.text = FlowEditorI18n.t(&"float.btn_dock")
	dock_btn.custom_minimum_size = Vector2(roundf(96.0 * s), roundf(30.0 * s))
	dock_btn.add_theme_font_size_override("font_size", base_fs)
	dock_btn.pressed.connect(func() -> void: set_floating(false))
	btn_row.add_child(dock_btn)
	_ph_dock_btn = dock_btn

	return root_panel

#endregion
