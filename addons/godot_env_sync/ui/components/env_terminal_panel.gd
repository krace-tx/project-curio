@tool
class_name EnvTerminalPanel
extends PanelContainer

## 底部构建日志终端卡片与任务进度条视图

@onready var _progress_bar: ProgressBar = get_node_or_null("%TaskProgressBar") as ProgressBar
@onready var _copy_btn: Button = get_node_or_null("%CopyLogButton") as Button
@onready var _clear_btn: Button = get_node_or_null("%ClearLogButton") as Button
@onready var _log_box: RichTextLabel = get_node_or_null("%LogBox") as RichTextLabel


func _ready() -> void:
	if _copy_btn != null:
		_copy_btn.pressed.connect(_on_copy_pressed)
	if _clear_btn != null:
		_clear_btn.pressed.connect(_on_clear_pressed)


func apply_theme(_scale_factor: float) -> void:
	EnvEditorTheme.bind_button_icon(_copy_btn, &"ActionCopy")
	EnvEditorTheme.bind_button_icon(_clear_btn, &"Clear")
	EnvEditorTheme.apply_output_font(_log_box)


func set_busy(busy: bool) -> void:
	if _progress_bar != null:
		_progress_bar.visible = busy
		_progress_bar.value = 18.0 if busy else 0.0


func tick_progress() -> void:
	if _progress_bar != null:
		_progress_bar.value = fmod(_progress_bar.value + 7.5, 100.0)


func append_line(text: String, color: Color = EnvEditorTheme.COLOR_LOG_DEFAULT) -> void:
	if _log_box == null:
		return
	_log_box.push_color(color)
	_log_box.add_text(text + "\n")
	_log_box.pop()


func append_lines(lines: PackedStringArray, color: Color = EnvEditorTheme.COLOR_LOG_DEFAULT) -> void:
	for line: String in lines:
		append_line(line, color)


func append_info(text: String) -> void:
	append_line(text, EnvEditorTheme.COLOR_LOG_INFO)


func append_success(text: String) -> void:
	append_line(text, EnvEditorTheme.COLOR_LOG_SUCCESS)


func append_warning(text: String) -> void:
	append_line(text, EnvEditorTheme.COLOR_LOG_WARN)


func append_error(text: String) -> void:
	append_line(text, EnvEditorTheme.COLOR_ERROR)


func _on_copy_pressed() -> void:
	if _log_box != null:
		DisplayServer.clipboard_set(_log_box.get_parsed_text())


func _on_clear_pressed() -> void:
	if _log_box != null:
		_log_box.clear()
