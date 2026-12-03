@tool
class_name ShieldExportOptionProperty
extends EditorProperty

## 导出预设 Shield 配置项自定义属性行，提供原生控件编辑能力与中文悬浮说明卡片。

const _TIP_MIN_WIDTH: float = 340.0

var _option_name: String = ""
var _value_type: Variant.Type = TYPE_STRING
var _description: String = ""
var _updating: bool = false
var _check_box: CheckBox = null
var _spin_box: SpinBox = null
var _line_edit: LineEdit = null


func _init(option_name: String = "", value_type: Variant.Type = TYPE_STRING, description: String = "") -> void:
	_option_name = option_name
	_value_type = value_type
	_description = description
	tooltip_text = description
	_build_editor_control()


func _update_property() -> void:
	var edited_obj: Object = get_edited_object()
	if edited_obj == null:
		return
	var current: Variant = edited_obj.get(get_edited_property())
	_updating = true
	if _check_box != null:
		_check_box.button_pressed = bool(current) if current != null else false
	elif _spin_box != null:
		_spin_box.value = float(int(current)) if current != null else 0.0
	elif _line_edit != null:
		var text_val: String = str(current) if current != null else ""
		if _line_edit.text != text_val:
			_line_edit.text = text_val
	_updating = false


func _make_custom_tooltip(for_text: String) -> Object:
	var desc: String = _description if not _description.is_empty() else for_text
	if desc.is_empty():
		return null
	var box: VBoxContainer = VBoxContainer.new()
	box.custom_minimum_size = Vector2(_TIP_MIN_WIDTH, 0.0)
	var header: RichTextLabel = RichTextLabel.new()
	header.bbcode_enabled = true
	header.fit_content = true
	header.scroll_active = false
	header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.text = "[color=#70bafa][b]Property[/b][/color] [b]%s[/b]\n%s" % [_option_name, desc]
	box.add_child(header)
	return box


func _build_editor_control() -> void:
	if _value_type == TYPE_BOOL:
		_check_box = CheckBox.new()
		_check_box.text = "On"
		_check_box.tooltip_text = _description
		_check_box.toggled.connect(_on_bool_toggled)
		add_child(_check_box)
		add_focusable(_check_box)
	elif _value_type == TYPE_INT:
		_spin_box = SpinBox.new()
		_spin_box.min_value = 0.0
		_spin_box.max_value = 999999.0
		_spin_box.step = 1.0
		_spin_box.rounded = true
		_spin_box.tooltip_text = _description
		_spin_box.value_changed.connect(_on_int_changed)
		add_child(_spin_box)
		add_focusable(_spin_box)
	else:
		_line_edit = LineEdit.new()
		_line_edit.tooltip_text = _description
		_line_edit.text_changed.connect(_on_string_changed)
		add_child(_line_edit)
		add_focusable(_line_edit)


func _on_bool_toggled(pressed: bool) -> void:
	if _updating:
		return
	emit_changed(get_edited_property(), pressed)


func _on_int_changed(value: float) -> void:
	if _updating:
		return
	emit_changed(get_edited_property(), int(value))


func _on_string_changed(new_text: String) -> void:
	if _updating:
		return
	emit_changed(get_edited_property(), new_text)
