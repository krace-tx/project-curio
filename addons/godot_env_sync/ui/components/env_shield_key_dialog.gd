@tool
class_name EnvShieldKeyDialog
extends Window

## Shield 主密钥导入与生成表单弹窗

signal key_imported(key_path: String)
signal generate_requested(key_path: String)

enum FormMode {
	IMPORT = 0,
	GENERATE = 1,
}

@onready var _bg_panel: PanelContainer = get_node_or_null("%BackgroundPanel") as PanelContainer
@onready var _target_edit: LineEdit = get_node_or_null("%TargetPathEdit") as LineEdit
@onready var _target_browse: Button = get_node_or_null("%TargetBrowseButton") as Button
@onready var _tabs: TabContainer = get_node_or_null("%ModeTabs") as TabContainer
@onready var _source_edit: LineEdit = get_node_or_null("%SourceFileEdit") as LineEdit
@onready var _source_browse: Button = get_node_or_null("%SourceBrowseButton") as Button
@onready var _paste_edit: TextEdit = get_node_or_null("%PasteContentEdit") as TextEdit
@onready var _gen_status_label: Label = get_node_or_null("%GenerateStatusLabel") as Label
@onready var _overwrite_check: CheckBox = get_node_or_null("%OverwriteCheck") as CheckBox
@onready var _error_label: Label = get_node_or_null("%ErrorLabel") as Label
@onready var _cancel_btn: Button = get_node_or_null("%CancelButton") as Button
@onready var _submit_btn: Button = get_node_or_null("%SubmitButton") as Button
@onready var _file_picker: FileDialog = get_node_or_null("%KeyFilePicker") as FileDialog

var _picking_target: bool = false


func _ready() -> void:
	close_requested.connect(hide)
	if _target_browse != null:
		_target_browse.pressed.connect(_on_browse_target)
	if _source_browse != null:
		_source_browse.pressed.connect(_on_browse_source)
	if _file_picker != null:
		_file_picker.file_selected.connect(_on_file_selected)
	if _tabs != null:
		_tabs.tab_changed.connect(_on_tab_changed)
	if _target_edit != null:
		_target_edit.text_changed.connect(func(_t: String) -> void: _sync_generate_state())
	if _cancel_btn != null:
		_cancel_btn.pressed.connect(hide)
	if _submit_btn != null:
		_submit_btn.pressed.connect(_on_submit_pressed)


func apply_theme(scale_factor: float) -> void:
	size = Vector2i(EnvEditorTheme.scaled(600.0, scale_factor), EnvEditorTheme.scaled(400.0, scale_factor))
	min_size = Vector2i(EnvEditorTheme.scaled(520.0, scale_factor), EnvEditorTheme.scaled(340.0, scale_factor))
	EnvEditorTheme.apply_editor_panel_style(_bg_panel)
	EnvEditorTheme.bind_button_icon(_target_browse, &"Folder")
	EnvEditorTheme.bind_button_icon(_source_browse, &"Folder")


func open_for_path(key_path: String, initial_mode: FormMode = FormMode.IMPORT) -> void:
	var target: String = key_path.strip_edges().replace("\\", "/")
	if target.is_empty():
		target = EnvShieldKeyService.default_key_path()
	if _target_edit != null:
		_target_edit.text = target
	if _source_edit != null:
		_source_edit.text = ""
	if _paste_edit != null:
		_paste_edit.text = ""
	if _overwrite_check != null:
		_overwrite_check.button_pressed = false
	_set_error("")
	if _tabs != null:
		_tabs.current_tab = int(initial_mode)
	_sync_generate_state()
	_sync_submit_button()
	popup_centered()


func _on_tab_changed(_idx: int) -> void:
	_set_error("")
	_sync_generate_state()
	_sync_submit_button()


func _sync_generate_state() -> void:
	var target: String = _current_target_path()
	var exists: bool = not target.is_empty() and FileAccess.file_exists(target)
	if _gen_status_label != null:
		_gen_status_label.text = "Key Exists" if exists else "Ready to Generate"
		_gen_status_label.add_theme_color_override(
			"font_color",
			EnvEditorTheme.COLOR_DRIFT if exists else EnvEditorTheme.COLOR_READY
		)
	if _overwrite_check != null:
		_overwrite_check.visible = exists


func _sync_submit_button() -> void:
	if _submit_btn == null or _tabs == null:
		return
	var is_gen: bool = _tabs.current_tab == int(FormMode.GENERATE)
	_submit_btn.text = "Generate" if is_gen else "Import"
	EnvEditorTheme.bind_button_icon(_submit_btn, &"Key" if is_gen else &"Load")


func _on_browse_target() -> void:
	if _file_picker == null:
		return
	_picking_target = true
	_file_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_file_picker.title = "Save Shield Key"
	_file_picker.filters = PackedStringArray(["*.skey ; Shield Key"])
	var base_dir: String = _current_target_path().get_base_dir()
	if not base_dir.is_empty() and DirAccess.dir_exists_absolute(base_dir):
		_file_picker.current_dir = base_dir
	_file_picker.popup_centered_ratio(0.6)


func _on_browse_source() -> void:
	if _file_picker == null:
		return
	_picking_target = false
	_file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_picker.title = "Import Shield Key"
	_file_picker.filters = PackedStringArray(["*.skey ; Shield Key"])
	_file_picker.popup_centered_ratio(0.6)


func _on_file_selected(selected: String) -> void:
	var clean: String = selected.strip_edges().replace("\\", "/")
	if _picking_target:
		if _target_edit != null:
			_target_edit.text = clean
		_sync_generate_state()
	else:
		if _source_edit != null:
			_source_edit.text = clean
	_set_error("")


func _on_submit_pressed() -> void:
	var target: String = _current_target_path()
	if target.is_empty():
		_set_error("Key path required")
		return
	if _tabs != null and _tabs.current_tab == int(FormMode.GENERATE):
		if FileAccess.file_exists(target) and (_overwrite_check == null or not _overwrite_check.button_pressed):
			_set_error("Confirm overwrite")
			return
		hide()
		generate_requested.emit(target)
		return

	var src_file: String = _source_edit.text.strip_edges() if _source_edit != null else ""
	var pasted: String = _paste_edit.text.strip_edges() if _paste_edit != null else ""
	var res: Dictionary
	if not src_file.is_empty():
		res = EnvShieldKeyService.import_from_file(src_file, target)
	elif not pasted.is_empty():
		res = EnvShieldKeyService.import_from_content(pasted, target)
	else:
		_set_error("Select file or paste key")
		return

	if not bool(res.get("ok", false)):
		_set_error(str(res.get("error", "Import failed")))
		return
	hide()
	key_imported.emit(str(res.get("path", target)))


func _current_target_path() -> String:
	return _target_edit.text.strip_edges().replace("\\", "/") if _target_edit != null else ""


func _set_error(msg: String) -> void:
	if _error_label == null:
		return
	_error_label.text = msg
	_error_label.visible = not msg.is_empty()
