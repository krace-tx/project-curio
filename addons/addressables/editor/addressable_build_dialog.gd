@tool
class_name AddressableBuildDialog
extends AcceptDialog

## 分包构建产物明细与错误诊断结果弹窗。
##
## 定位：在点击构建分包完成后直观展示输出目录、各物理分包文件体积清单或失败原因，并支持一键打开磁盘目录。
## 核心流程：present_result 解析后端返回字典与 manifest.json -> 渲染产物树或错误面板 -> 响应打开目录动作。
## 依赖边界：归属 addons/addressables/editor，惰性初始化子节点以兼容编辑器热重载。

#region Constants
## 自定义打开目录按钮动作标识。
const _ACTION_OPEN_DIR: String = "open_output_dir"
#endregion


#region Private State
var _scale: float = 1.0
var _output_dir_abs: String = ""
var _out_lbl: Label = null
var _out_edit: LineEdit = null
var _artifact_tree: Tree = null
var _err_box: TextEdit = null
var _open_btn: Button = null
#endregion


#region Lifecycle
func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(_artifact_tree) and _artifact_tree.get_parent() != null:
		return
	for old_child: Node in get_children():
		if old_child is VBoxContainer and old_child.name == "BuildResultBody":
			remove_child(old_child)
			old_child.free()

	_scale = AddressableEditorTheme.editor_scale()
	var body: VBoxContainer = VBoxContainer.new()
	body.name = "BuildResultBody"
	body.custom_minimum_size = Vector2(
		AddressableEditorTheme.scaled(520.0, _scale),
		AddressableEditorTheme.scaled(260.0, _scale)
	)
	body.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))

	var path_row: HBoxContainer = HBoxContainer.new()
	path_row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	_out_lbl = Label.new()
	_out_lbl.custom_minimum_size = Vector2(AddressableEditorTheme.scaled(72.0, _scale), 0.0)
	_out_edit = LineEdit.new()
	_out_edit.editable = false
	_out_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	path_row.add_child(_out_lbl)
	path_row.add_child(_out_edit)
	body.add_child(path_row)

	var well: PanelContainer = PanelContainer.new()
	well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	well.add_theme_stylebox_override("panel", AddressableEditorTheme.make_tree_well_style(_scale))
	_artifact_tree = Tree.new()
	_artifact_tree.columns = 3
	_artifact_tree.hide_root = true
	_artifact_tree.select_mode = Tree.SELECT_ROW
	_artifact_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_artifact_tree.set_column_titles_visible(true)
	_artifact_tree.set_column_expand(0, true)
	_artifact_tree.set_column_expand_ratio(0, 4)
	_artifact_tree.set_column_expand(1, false)
	_artifact_tree.set_column_custom_minimum_width(1, AddressableEditorTheme.scaled(110.0, _scale))
	_artifact_tree.set_column_expand(2, false)
	_artifact_tree.set_column_custom_minimum_width(2, AddressableEditorTheme.scaled(108.0, _scale))
	_artifact_tree.set_column_title_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
	well.add_child(_artifact_tree)

	_err_box = TextEdit.new()
	_err_box.editable = false
	_err_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_err_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_err_box.visible = false
	well.add_child(_err_box)

	body.add_child(well)
	add_child(body)

	if _open_btn == null or not is_instance_valid(_open_btn):
		_open_btn = add_button("", true, _ACTION_OPEN_DIR)
		custom_action.connect(_on_custom_action)
	refresh_locale()


## 按当前编辑器界面语言刷新弹窗标题、表头与按钮文本。
func refresh_locale() -> void:
	_ensure_ui()
	title = AddressableEditorI18n.t(&"dlg.build_title")
	ok_button_text = AddressableEditorI18n.t(&"dlg.close")
	if is_instance_valid(_open_btn):
		_open_btn.text = AddressableEditorI18n.t(&"dlg.open_dir")
	_out_lbl.text = AddressableEditorI18n.t(&"lbl.output_dir")
	_artifact_tree.set_column_title(0, AddressableEditorI18n.t(&"col.artifact"))
	_artifact_tree.set_column_title(1, AddressableEditorI18n.t(&"col.policy"))
	_artifact_tree.set_column_title(2, AddressableEditorI18n.t(&"col.size"))
#endregion


#region Presentation
## 展示构建结果并统计实际产出的物理包体总数，供主工作区状态栏联动显示。
func present_result(res: Dictionary, show_popup: bool = true) -> int:
	_ensure_ui()
	refresh_locale()
	var ok: bool = bool(res.get("ok", false))
	_output_dir_abs = _resolve_output_dir(res)
	_out_edit.text = _output_dir_abs if not _output_dir_abs.is_empty() else "—"
	_out_edit.tooltip_text = _out_edit.text
	if is_instance_valid(_open_btn):
		_open_btn.visible = ok and not _output_dir_abs.is_empty()

	_artifact_tree.visible = ok
	_err_box.visible = not ok
	var pack_total: int = 0
	if ok:
		pack_total = _populate_artifacts(_output_dir_abs)
	else:
		_err_box.text = str(res.get("error", "Build failed"))

	if show_popup:
		popup_centered()
	return pack_total


func _populate_artifacts(dir_abs: String) -> int:
	_artifact_tree.clear()
	var root: TreeItem = _artifact_tree.create_item()
	if dir_abs.is_empty():
		return 0
	var count: int = 0

	var base_spck: String = dir_abs.path_join("base.spck")
	if FileAccess.file_exists(base_spck):
		_add_artifact_row(root, "base.spck", AddressableEditorI18n.t(&"tag.local"), _raw_file_size(base_spck), true)
		count += 1

	var manifest_fp: String = dir_abs.path_join("manifest.json")
	if FileAccess.file_exists(manifest_fp):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_fp))
		if parsed is Dictionary:
			var packs: Variant = (parsed as Dictionary).get("packs", [])
			if packs is Array:
				for raw_pk: Variant in packs as Array:
					if not (raw_pk is Dictionary):
						continue
					var pk: Dictionary = raw_pk as Dictionary
					var rel_file: String = str(pk.get("file", ""))
					var stg: String = str(pk.get("stage", "on_demand"))
					var pol_txt: String = AddressableEditorI18n.t(&"tag.local" if stg == "boot" else &"tag.remote")
					var sz: int = int(pk.get("size", _raw_file_size(dir_abs.path_join(rel_file))))
					_add_artifact_row(root, rel_file, pol_txt, sz, false)
					count += 1
		_add_artifact_row(root, "manifest.json", "Manifest", _raw_file_size(manifest_fp), false)

	var sig_fp: String = dir_abs.path_join("manifest.sig")
	if FileAccess.file_exists(sig_fp):
		_add_artifact_row(root, "manifest.sig", "Ed25519", _raw_file_size(sig_fp), false)
	return count


func _add_artifact_row(root: TreeItem, rel_name: String, badge: String, byte_sz: int, highlight: bool) -> void:
	var row: TreeItem = _artifact_tree.create_item(root)
	var muted: Color = AddressableEditorTheme.color_muted()
	row.set_text(0, rel_name)
	row.set_tooltip_text(0, _output_dir_abs.path_join(rel_name))
	row.set_icon(0, AddressableEditorTheme.icon(&"PackedDataContainer" if rel_name.ends_with("pck") else &"TextFile"))
	if highlight:
		row.set_custom_color(0, AddressableEditorTheme.color_strong())
	row.set_text(1, badge)
	row.set_custom_color(1, AddressableEditorTheme.color_accent() if highlight else muted)
	row.set_text(2, AddressableEditorTheme.format_bytes(byte_sz))
	row.set_text_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
	row.set_custom_color(2, muted)


static func _resolve_output_dir(res: Dictionary) -> String:
	var out_dir: String = str(res.get("output_dir", "")).strip_edges()
	if not out_dir.is_empty():
		return out_dir
	var m_path: String = str(res.get("manifest_path", "")).strip_edges()
	if not m_path.is_empty():
		return m_path.get_base_dir()
	return ""


static func _raw_file_size(abs_path: String) -> int:
	if not FileAccess.file_exists(abs_path):
		return 0
	var fa: FileAccess = FileAccess.open(abs_path, FileAccess.READ)
	return int(fa.get_length()) if fa != null else 0


func _on_custom_action(action: StringName) -> void:
	if String(action) == _ACTION_OPEN_DIR and not _output_dir_abs.is_empty():
		OS.shell_open(_output_dir_abs)
#endregion
