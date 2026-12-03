@tool
class_name SteamTerminalPanel
extends PanelContainer

## 底部构建日志终端卡片，动态绑定编辑器 Output 面板原生背景与字体

@onready var _header_panel: PanelContainer = get_node_or_null("%TerminalHeader") as PanelContainer
@onready var _title_label: Label = get_node_or_null("%LogTitleLabel") as Label
@onready var _progress_bar: ProgressBar = get_node_or_null("%TaskProgressBar") as ProgressBar
@onready var _copy_btn: Button = get_node_or_null("%CopyLogButton") as Button
@onready var _clear_btn: Button = get_node_or_null("%ClearLogButton") as Button
@onready var _log_box: RichTextLabel = get_node_or_null("%LogBox") as RichTextLabel


func _ready() -> void:
	apply_locale()
	apply_theme(SteamEditorTheme.editor_scale())
	if _copy_btn != null:
		_copy_btn.pressed.connect(_on_copy_pressed)
	if _clear_btn != null:
		_clear_btn.pressed.connect(_on_clear_pressed)


func apply_theme(scale_factor: float) -> void:
	SteamEditorTheme.apply_terminal_style(self, _header_panel, _log_box, scale_factor)
	SteamEditorTheme.apply_section_label(_title_label)
	SteamEditorTheme.bind_button_icon(_copy_btn, &"ActionCopy")
	SteamEditorTheme.bind_button_icon(_clear_btn, &"Clear")
	SteamEditorTheme.apply_output_font(_log_box)
	var min_btn := Vector2(SteamEditorTheme.scaled(68.0, scale_factor), SteamEditorTheme.scaled(32.0, scale_factor))
	if _copy_btn != null:
		_copy_btn.custom_minimum_size = min_btn
	if _clear_btn != null:
		_clear_btn.custom_minimum_size = min_btn


func apply_locale() -> void:
	if _title_label != null:
		_title_label.text = SteamEditorI18n.t(&"sec.output")
	if _copy_btn != null:
		_copy_btn.text = SteamEditorI18n.t(&"btn.copy")
	if _clear_btn != null:
		_clear_btn.text = SteamEditorI18n.t(&"btn.clear")


func set_busy(busy: bool) -> void:
	if _progress_bar != null:
		_progress_bar.visible = busy
		_progress_bar.value = 18.0 if busy else 0.0


func tick_progress() -> void:
	if _progress_bar != null:
		_progress_bar.value = fmod(_progress_bar.value + 7.5, 100.0)


func append_line(text: String, color: Color = Color(0, 0, 0, 0)) -> void:
	if _log_box == null:
		return
	var resolved: Color = SteamEditorTheme.color_font() if color.a <= 0.001 else color
	_log_box.push_color(resolved)
	_log_box.add_text(text + "\n")
	_log_box.pop()


func append_lines(lines: PackedStringArray, color: Color = Color(0, 0, 0, 0)) -> void:
	for line: String in lines:
		append_line(line, color)


func append_info(text: String) -> void:
	append_line(text, SteamEditorTheme.color_accent())


func append_success(text: String) -> void:
	append_line(text, SteamEditorTheme.color_success())


func append_warning(text: String) -> void:
	append_line(text, SteamEditorTheme.color_warning())


func append_error(text: String) -> void:
	append_line(text, SteamEditorTheme.color_error())


func _on_copy_pressed() -> void:
	if _log_box != null:
		DisplayServer.clipboard_set(_log_box.get_parsed_text())


func _on_clear_pressed() -> void:
	if _log_box != null:
		_log_box.clear()
