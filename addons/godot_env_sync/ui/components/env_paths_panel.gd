@tool
class_name EnvPathsPanel
extends PanelContainer

## 工具链根目录与可展开单项路径覆写表单面板

signal paths_changed(paths: EnvSyncPaths)
signal shield_key_setup_requested()

@onready var _advanced_btn: Button = get_node_or_null("%AdvancedToggle") as Button
@onready var _advanced_rows: VBoxContainer = get_node_or_null("%AdvancedRows") as VBoxContainer
@onready var _root_row: EnvPathRow = get_node_or_null("%ToolchainRootRow") as EnvPathRow
@onready var _sdk_row: EnvPathRow = get_node_or_null("%AndroidSdkRow") as EnvPathRow
@onready var _jdk_row: EnvPathRow = get_node_or_null("%JavaSdkRow") as EnvPathRow
@onready var _src_row: EnvPathRow = get_node_or_null("%GodotSourceRow") as EnvPathRow
@onready var _shield_key_row: EnvShieldKeyRow = get_node_or_null("%ShieldKeyRow") as EnvShieldKeyRow
@onready var _shield_row: EnvPathRow = get_node_or_null("%ShieldOutRow") as EnvPathRow
@onready var _keystore_row: EnvPathRow = get_node_or_null("%KeystoreRow") as EnvPathRow
@onready var _vulkan_row: EnvPathRow = get_node_or_null("%VulkanSdkRow") as EnvPathRow
@onready var _dir_picker: FileDialog = get_node_or_null("%DirPicker") as FileDialog

var _picking_row: EnvPathRow = null
var _last_root: String = ""


func _ready() -> void:
	for row: EnvPathRow in _all_rows():
		row.path_submitted.connect(_on_row_submitted.bind(row))
		row.browse_requested.connect(_on_browse_requested)
	if _shield_key_row != null:
		_shield_key_row.visible = DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://addons/shield_exporter"))
		_shield_key_row.path_submitted.connect(func(_p: String) -> void: paths_changed.emit(collect_paths()))
		_shield_key_row.setup_requested.connect(func() -> void: shield_key_setup_requested.emit())
	if _advanced_btn != null:
		_advanced_btn.pressed.connect(_on_toggle_advanced)
	if _vulkan_row != null:
		_vulkan_row.visible = EnvHostProfile.needs_vulkan_sdk()
	if _dir_picker != null:
		_dir_picker.dir_selected.connect(_on_picker_selected)
		_dir_picker.file_selected.connect(_on_picker_selected)


func apply_theme(scale_factor: float) -> void:
	for row: EnvPathRow in _all_rows():
		row.apply_theme(scale_factor)
	if _shield_key_row != null:
		_shield_key_row.apply_theme(scale_factor)
	_sync_advanced_button()


func fill_missing(defaults: EnvSyncPaths) -> void:
	if defaults == null:
		return
	if _root_row != null:
		_root_row.fill_if_empty(defaults.toolchain_root)
		_last_root = _root_row.get_path_value()
	if _sdk_row != null:
		_sdk_row.fill_if_empty(defaults.android_sdk_path)
	if _jdk_row != null:
		_jdk_row.fill_if_empty(defaults.java_sdk_path)
	if _src_row != null:
		_src_row.fill_if_empty(defaults.godot_src_path)
	if _shield_key_row != null and _shield_key_row.visible:
		_shield_key_row.fill_if_empty(defaults.shield_key_path)
	if _shield_row != null:
		_shield_row.fill_if_empty(defaults.shield_templates_dir)
	if _keystore_row != null:
		_keystore_row.fill_if_empty(defaults.keystore_path)
	if _vulkan_row != null and _vulkan_row.visible:
		_vulkan_row.fill_if_empty(defaults.vulkan_sdk_path)


func set_shield_key_path(key_path: String) -> void:
	if _shield_key_row != null:
		_shield_key_row.set_path_value(key_path)


func set_shield_key_ready(is_ready: bool) -> void:
	if _shield_key_row != null:
		_shield_key_row.set_ready_state(is_ready)


func collect_paths() -> EnvSyncPaths:
	return EnvSyncPaths.create(
		_sdk_row.get_path_value() if _sdk_row != null else "",
		_jdk_row.get_path_value() if _jdk_row != null else "",
		_src_row.get_path_value() if _src_row != null else "",
		_root_row.get_path_value() if _root_row != null else "",
		_shield_row.get_path_value() if _shield_row != null else "",
		_keystore_row.get_path_value() if _keystore_row != null else "",
		_vulkan_row.get_path_value() if _vulkan_row != null and _vulkan_row.visible else "",
		_shield_key_row.get_path_value() if _shield_key_row != null and _shield_key_row.visible else ""
	)


func _all_rows() -> Array[EnvPathRow]:
	var rows: Array[EnvPathRow] = []
	for r: EnvPathRow in [_root_row, _sdk_row, _jdk_row, _src_row, _shield_row, _keystore_row, _vulkan_row]:
		if r != null:
			rows.append(r)
	return rows


func _on_toggle_advanced() -> void:
	if _advanced_rows != null:
		_advanced_rows.visible = not _advanced_rows.visible
		_sync_advanced_button()


func _sync_advanced_button() -> void:
	if _advanced_btn == null or _advanced_rows == null:
		return
	var expanded: bool = _advanced_rows.visible
	_advanced_btn.text = "Less" if expanded else "More"
	EnvEditorTheme.bind_button_icon(_advanced_btn, &"GuiTreeArrowDown" if expanded else &"GuiTreeArrowRight")


func _on_row_submitted(_new_path: String, row: EnvPathRow) -> void:
	if row == _root_row:
		_reset_derived_if_under_previous_root()
	paths_changed.emit(collect_paths())


func _on_browse_requested(row: EnvPathRow) -> void:
	if _dir_picker == null or row == null:
		return
	_picking_row = row
	_dir_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE if row.pick_file else FileDialog.FILE_MODE_OPEN_DIR
	_dir_picker.title = "Select File" if row.pick_file else "Open a Directory"
	_dir_picker.filters = PackedStringArray(["*.keystore ; Keystore Files"]) if row.pick_file else PackedStringArray()
	var cur: String = row.get_path_value()
	var probe_dir: String = cur.get_base_dir() if row.pick_file else cur
	if not probe_dir.is_empty() and DirAccess.dir_exists_absolute(probe_dir):
		_dir_picker.current_dir = probe_dir
	_dir_picker.popup_centered_ratio(0.65)


func _on_picker_selected(selected_path: String) -> void:
	if _picking_row == null:
		return
	var target: EnvPathRow = _picking_row
	_picking_row = null
	target.set_path_value(selected_path)
	if target == _root_row:
		_reset_derived_if_under_previous_root()
	paths_changed.emit(collect_paths())


func _reset_derived_if_under_previous_root() -> void:
	var new_root: String = _root_row.get_path_value() if _root_row != null else ""
	if not _last_root.is_empty() and new_root != _last_root:
		for derived: EnvPathRow in [_shield_row, _keystore_row, _vulkan_row]:
			if derived != null and derived.get_path_value().begins_with(_last_root):
				derived.set_path_value("")
	_last_root = new_root
