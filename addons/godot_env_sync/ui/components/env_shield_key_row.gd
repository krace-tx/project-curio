@tool
class_name EnvShieldKeyRow
extends HBoxContainer

## Shield 主密钥路径输入与单按钮二级弹窗触发行

signal path_submitted(new_path: String)
signal setup_requested()

@onready var _label: Label = get_node_or_null("%PathLabel") as Label
@onready var _edit: LineEdit = get_node_or_null("%PathEdit") as LineEdit
@onready var _action_btn: Button = get_node_or_null("%ActionButton") as Button


func _ready() -> void:
	if _edit != null:
		_edit.text_submitted.connect(func(new_text: String) -> void: path_submitted.emit(new_text.strip_edges()))
	if _action_btn != null:
		_action_btn.pressed.connect(func() -> void: setup_requested.emit())


func apply_theme(scale_factor: float) -> void:
	EnvEditorTheme.bind_button_icon(_action_btn, &"Key")
	if _label != null:
		_label.custom_minimum_size = Vector2(EnvEditorTheme.scaled(116.0, scale_factor), 0)
	if _edit != null:
		_edit.custom_minimum_size = Vector2(0, EnvEditorTheme.scaled(30.0, scale_factor))
	if _action_btn != null:
		_action_btn.custom_minimum_size = Vector2(EnvEditorTheme.scaled(88.0, scale_factor), EnvEditorTheme.scaled(30.0, scale_factor))


func set_ready_state(is_ready: bool) -> void:
	if _action_btn != null:
		_action_btn.text = "Manage" if is_ready else "Setup"


func get_path_value() -> String:
	return _edit.text.strip_edges().replace("\\", "/") if _edit != null else ""


func set_path_value(value: String) -> void:
	if _edit != null:
		_edit.text = value.strip_edges().replace("\\", "/")


func fill_if_empty(value: String) -> void:
	if _edit != null and _edit.text.strip_edges().is_empty() and not value.strip_edges().is_empty():
		_edit.text = value.strip_edges().replace("\\", "/")
