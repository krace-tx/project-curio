@tool
class_name EnvPathRow
extends HBoxContainer

## 可复用单行目录或文件路径输入与浏览预制体控件

signal path_submitted(new_path: String)
signal browse_requested(row: EnvPathRow)

@export var label_text: String = "Path":
	set(value):
		label_text = value
		if _label != null:
			_label.text = value

@export var pick_file: bool = false

@onready var _label: Label = get_node_or_null("%PathLabel") as Label
@onready var _edit: LineEdit = get_node_or_null("%PathEdit") as LineEdit
@onready var _browse_btn: Button = get_node_or_null("%BrowseButton") as Button


func _ready() -> void:
	if _label != null:
		_label.text = label_text
	if _edit != null:
		_edit.text_submitted.connect(func(new_text: String) -> void: path_submitted.emit(new_text.strip_edges()))
	if _browse_btn != null:
		_browse_btn.pressed.connect(func() -> void: browse_requested.emit(self))


func apply_theme(scale_factor: float) -> void:
	EnvEditorTheme.bind_button_icon(_browse_btn, &"Folder")
	if _label != null:
		_label.custom_minimum_size = Vector2(EnvEditorTheme.scaled(116.0, scale_factor), 0)
	if _edit != null:
		_edit.custom_minimum_size = Vector2(0, EnvEditorTheme.scaled(30.0, scale_factor))
	if _browse_btn != null:
		_browse_btn.custom_minimum_size = Vector2(EnvEditorTheme.scaled(88.0, scale_factor), EnvEditorTheme.scaled(30.0, scale_factor))


func get_path_value() -> String:
	return _edit.text.strip_edges().replace("\\", "/") if _edit != null else ""


func set_path_value(value: String) -> void:
	if _edit != null:
		_edit.text = value.strip_edges().replace("\\", "/")


func fill_if_empty(value: String) -> void:
	if _edit != null and _edit.text.strip_edges().is_empty() and not value.strip_edges().is_empty():
		_edit.text = value.strip_edges().replace("\\", "/")
