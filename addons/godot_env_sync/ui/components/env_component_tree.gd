@tool
class_name EnvComponentTree
extends PanelContainer

## 分组工具链状态矩阵视图与行内 Action 按钮交互控制器

signal action_requested(item: EnvSyncReport.ComponentItem)

const COL_ACTION: int = 4
const CLICK_DEBOUNCE_MSEC: int = 180

@onready var _tree: Tree = get_node_or_null("%ComponentTree") as Tree

var _ed_scale: float = 1.0
var _busy: bool = false
var _active_item_id: StringName = &""
var _spinner_step: int = 0
var _row_items_by_id: Dictionary = {}
var _hovered_action_row: TreeItem = null
var _last_trigger_msec: int = 0


func _ready() -> void:
	if _tree != null:
		_tree.gui_input.connect(_on_tree_gui_input)
		_tree.mouse_exited.connect(_clear_action_hover)


func apply_theme(scale_factor: float) -> void:
	_ed_scale = scale_factor
	if _tree == null:
		return
	var empty_sb := StyleBoxEmpty.new()
	for sb_name: StringName in [&"panel", &"hover", &"hovered", &"hovered_dimmed", &"custom_button_hover", &"button_hover", &"focus", &"selected", &"selected_focus"]:
		_tree.add_theme_stylebox_override(sb_name, empty_sb)
	_tree.add_theme_constant_override("v_separation", EnvEditorTheme.scaled(7.0, _ed_scale))
	_tree.add_theme_constant_override("h_separation", EnvEditorTheme.scaled(10.0, _ed_scale))

	var titles: Array[String] = ["Component", "Required", "Status", "Path", "Action"]
	var widths: Array[int] = [185, 132, 116, 320, 124]
	for col: int in range(5):
		_tree.set_column_title(col, titles[col])
		_tree.set_column_title_alignment(col, HORIZONTAL_ALIGNMENT_CENTER if col == COL_ACTION else HORIZONTAL_ALIGNMENT_LEFT)
		_tree.set_column_expand(col, col == 3)
		_tree.set_column_custom_minimum_width(col, EnvEditorTheme.scaled(float(widths[col]), _ed_scale))


func render_report(report: EnvSyncReport, busy: bool, active_id: StringName, spinner_step: int, reset_scroll: bool = false) -> void:
	if _tree == null or report == null:
		return
	_busy = busy
	_active_item_id = active_id
	_spinner_step = spinner_step
	_hovered_action_row = null
	_row_items_by_id.clear()
	_tree.clear()

	var root: TreeItem = _tree.create_item()
	var counts: Dictionary = _count_group_progress(report.items)
	var groups: Dictionary = {}
	var row_idx: int = 0

	for comp: EnvSyncReport.ComponentItem in report.items:
		if not groups.has(comp.group):
			groups[comp.group] = _create_group_row(root, comp.group, counts[comp.group] as Vector2i)
			row_idx = 0
		var row: TreeItem = _create_component_row(groups[comp.group] as TreeItem, comp, (row_idx % 2) == 1)
		row_idx += 1
		if comp.id != &"":
			_row_items_by_id[comp.id] = row

	if reset_scroll:
		var first_group: TreeItem = root.get_first_child()
		if first_group != null:
			_tree.scroll_to_item(first_group)


func set_busy_state(busy: bool, active_id: StringName, spinner_step: int) -> void:
	_busy = busy
	_active_item_id = active_id
	_spinner_step = spinner_step
	_clear_action_hover()
	for id_key: Variant in _row_items_by_id.keys():
		var row: TreeItem = _row_items_by_id[id_key] as TreeItem
		if row != null and is_instance_valid(row):
			var comp: EnvSyncReport.ComponentItem = row.get_metadata(0) as EnvSyncReport.ComponentItem
			if comp != null:
				_apply_row_visual_state(row, comp, bool(row.get_metadata(1)))


func tick_spinner(active_id: StringName, spinner_step: int) -> void:
	_active_item_id = active_id
	_spinner_step = spinner_step
	if active_id == &"" or not _row_items_by_id.has(active_id):
		return
	var row: TreeItem = _row_items_by_id[active_id] as TreeItem
	if row != null and is_instance_valid(row):
		row.set_icon(2, EnvEditorTheme.icon(EnvEditorTheme.spinner_icon_name(spinner_step)))
		if _tree != null:
			_tree.queue_redraw()


func _count_group_progress(items: Array[EnvSyncReport.ComponentItem]) -> Dictionary:
	var counts: Dictionary = {}
	for comp: EnvSyncReport.ComponentItem in items:
		var cur: Vector2i = counts.get(comp.group, Vector2i.ZERO) as Vector2i
		cur.y += 1
		if comp.is_ready():
			cur.x += 1
		counts[comp.group] = cur
	return counts


func _create_group_row(root: TreeItem, group_name: String, progress: Vector2i) -> TreeItem:
	var g_item: TreeItem = _tree.create_item(root)
	g_item.set_text(0, group_name)
	g_item.set_icon(0, EnvEditorTheme.icon(&"Folder"))
	g_item.set_custom_color(0, Color(0.88, 0.92, 0.98))
	g_item.set_text(2, "%d / %d" % [progress.x, progress.y])
	g_item.set_custom_color(2, Color(0.58, 0.64, 0.72))
	for col: int in range(5):
		g_item.set_selectable(col, false)
		g_item.set_custom_bg_color(col, Color(1.0, 1.0, 1.0, 0.045))
	return g_item


func _create_component_row(parent_item: TreeItem, comp: EnvSyncReport.ComponentItem, is_zebra: bool) -> TreeItem:
	var row: TreeItem = _tree.create_item(parent_item)
	row.set_text(0, comp.title)
	row.set_text(1, comp.required_version)
	row.set_custom_color(1, Color(0.76, 0.80, 0.86))
	row.set_text(3, comp.path if not comp.path.is_empty() else "—")
	row.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
	row.set_custom_color(3, Color(0.45, 0.50, 0.56) if comp.path.is_empty() else Color(0.78, 0.82, 0.88))
	if not comp.path.is_empty():
		row.set_tooltip_text(3, comp.path)
	row.set_metadata(0, comp)
	row.set_metadata(1, is_zebra)
	for col: int in range(5):
		row.set_selectable(col, false)
	_apply_row_visual_state(row, comp, is_zebra)
	return row


func _apply_row_visual_state(row: TreeItem, comp: EnvSyncReport.ComponentItem, is_zebra: bool) -> void:
	var is_active: bool = _busy and _active_item_id != &"" and comp.id == _active_item_id
	var base_bg := Color(0.20, 0.46, 0.92, 0.16) if is_active else (Color(1.0, 1.0, 1.0, 0.018) if is_zebra else Color(0.0, 0.0, 0.0, 0.0))
	for col: int in range(5):
		row.set_custom_bg_color(col, base_bg)

	if is_active:
		_set_status_cell(row, "Working", EnvEditorTheme.spinner_icon_name(_spinner_step), EnvEditorTheme.COLOR_RUNNING)
	elif comp.status == EnvSyncReport.Status.READY:
		_set_status_cell(row, "Ready", &"StatusSuccess", EnvEditorTheme.COLOR_READY)
	elif comp.status == EnvSyncReport.Status.OUTDATED:
		_set_status_cell(row, "Outdated", &"StatusWarning", EnvEditorTheme.COLOR_DRIFT)
	elif comp.status == EnvSyncReport.Status.OPTIONAL:
		_set_status_cell(row, "Optional", &"GuiRadioUnchecked", EnvEditorTheme.COLOR_OPTIONAL)
	else:
		_set_status_cell(row, "Missing", &"StatusError", EnvEditorTheme.COLOR_ERROR)

	if comp.is_actionable():
		row.set_cell_mode(COL_ACTION, TreeItem.CELL_MODE_CUSTOM)
		row.set_text(COL_ACTION, "")
		row.set_custom_draw_callback(COL_ACTION, _draw_action_cell)
	else:
		row.set_cell_mode(COL_ACTION, TreeItem.CELL_MODE_STRING)
		row.set_text(COL_ACTION, "")


func _set_status_cell(row: TreeItem, text: String, icon_name: StringName, color: Color) -> void:
	row.set_text(2, text)
	row.set_icon(2, EnvEditorTheme.icon(icon_name))
	row.set_custom_color(2, color)


func _draw_action_cell(item: TreeItem, rect: Rect2) -> void:
	var comp: EnvSyncReport.ComponentItem = _component_of(item)
	if comp == null:
		return
	var is_active: bool = _busy and _active_item_id != &"" and comp.id == _active_item_id
	var is_hovered: bool = (not _busy) and (_hovered_action_row == item)
	EnvActionCellPainter.draw_action_cell(_tree, rect, comp, _busy, is_active, is_hovered, _ed_scale, _spinner_step)


func _on_tree_gui_input(event: InputEvent) -> void:
	if _tree == null:
		return
	if event is InputEventMouseMotion:
		var pos: Vector2 = (event as InputEventMouseMotion).position
		var hit_item: TreeItem = _tree.get_item_at_position(pos)
		var hit_col: int = _tree.get_column_at_position(pos)
		if not _busy and hit_col == COL_ACTION and _is_actionable(hit_item):
			_set_action_hover(hit_item)
			_tree.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		else:
			_clear_action_hover()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not _busy:
			var hit_item: TreeItem = _tree.get_item_at_position(mb.position)
			var hit_col: int = _tree.get_column_at_position(mb.position)
			if hit_col == COL_ACTION and _is_actionable(hit_item):
				_tree.accept_event()
				_emit_row_action(hit_item)


func _emit_row_action(item: TreeItem) -> void:
	var now_ms: int = Time.get_ticks_msec()
	if now_ms - _last_trigger_msec < CLICK_DEBOUNCE_MSEC or _busy:
		return
	_last_trigger_msec = now_ms
	var comp: EnvSyncReport.ComponentItem = _component_of(item)
	if comp != null and comp.is_actionable():
		action_requested.emit(comp)


func _component_of(item: TreeItem) -> EnvSyncReport.ComponentItem:
	return item.get_metadata(0) as EnvSyncReport.ComponentItem if item != null else null


func _is_actionable(item: TreeItem) -> bool:
	var comp: EnvSyncReport.ComponentItem = _component_of(item)
	return comp != null and comp.is_actionable()


func _set_action_hover(item: TreeItem) -> void:
	if _hovered_action_row == item:
		return
	_hovered_action_row = item
	if _tree != null:
		_tree.queue_redraw()


func _clear_action_hover() -> void:
	if _hovered_action_row != null:
		_hovered_action_row = null
		if _tree != null:
			_tree.queue_redraw()
	if _tree != null:
		_tree.mouse_default_cursor_shape = Control.CURSOR_ARROW
