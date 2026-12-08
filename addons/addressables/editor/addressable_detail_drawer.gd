@tool
class_name AddressableDetailDrawer
extends PanelContainer

## 嵌入 Godot 右侧原生 Inspector 面板的分组策略与寻址资源属性表单。
##
## 定位：沿用 EditorInspectorCategory 分类栏与双栏属性表规范，在右侧 Inspector Dock 内直接编辑分组与寻址条目。
## 核心流程：由 EditorInspectorPlugin 注入右侧检视器 -> show_group 或 show_asset 切换表单 -> 变更即时自动保存。
## 依赖边界：归属 addons/addressables/editor，纯原生主题检视器嵌入控件。

#region Signals
## 分组四象限策略或依赖勾选发生变更时发射。
signal group_settings_edited(group_idx: int, is_local: bool, allow_scripts: bool, restart_req: bool, default_labels: String, deps: PackedStringArray)
## 资源或目录条目的寻址地址、标签与后缀过滤被修改时发射。
signal asset_entry_edited(group_idx: int, entry_idx: int, new_key: String, new_labels: String, new_exts: String)
## 请求在左侧文件系统中高亮定位目标路径。
signal locate_requested(vpath: String)
#endregion


#region Private Controls & State
var _scale: float = 1.0
var _updating: bool = false
var _mode: String = "empty"
var _cur_group_idx: int = -1
var _cur_entry_idx: int = -1
var _cur_group_ref: AddressableGroup = null
var _cur_all_groups: Array[AddressableGroup] = []
var _cur_asset_meta: Dictionary = {}
var _cur_snippet: String = ""

var _header_icon: TextureRect = null
var _title_label: Label = null
var _empty_label: Label = null

var _group_box: VBoxContainer = null
var _lbl_pack_mode: Label = null
var _lbl_content: Label = null
var _lbl_hot_update: Label = null
var _lbl_default_labels: Label = null
var _lbl_deps_hdr: Label = null
var _delivery_opt: OptionButton = null
var _policy_opt: OptionButton = null
var _update_opt: OptionButton = null
var _group_labels_edit: LineEdit = null
var _deps_list_box: VBoxContainer = null

var _asset_box: VBoxContainer = null
var _lbl_address: Label = null
var _lbl_exts: Label = null
var _lbl_labels: Label = null
var _lbl_path: Label = null
var _lbl_uid: Label = null
var _lbl_snippet_hdr: Label = null
var _asset_key_edit: LineEdit = null
var _asset_exts_row: HBoxContainer = null
var _asset_exts_edit: LineEdit = null
var _asset_labels_edit: LineEdit = null
var _asset_path_edit: LineEdit = null
var _asset_uid_edit: LineEdit = null
var _code_preview: LineEdit = null
var _copy_btn: Button = null
var _loc_btn: Button = null
#endregion


#region Lifecycle & UI Construction
func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(_group_box) and _group_box.get_parent() != null:
		return
	for old_child: Node in get_children():
		remove_child(old_child)
		old_child.free()

	_header_icon = TextureRect.new()
	_title_label = Label.new()
	_empty_label = Label.new()
	_group_box = VBoxContainer.new()
	_lbl_pack_mode = Label.new()
	_lbl_content = Label.new()
	_lbl_hot_update = Label.new()
	_lbl_default_labels = Label.new()
	_lbl_deps_hdr = Label.new()
	_delivery_opt = OptionButton.new()
	_policy_opt = OptionButton.new()
	_update_opt = OptionButton.new()
	_group_labels_edit = LineEdit.new()
	_deps_list_box = VBoxContainer.new()

	_asset_box = VBoxContainer.new()
	_lbl_address = Label.new()
	_lbl_exts = Label.new()
	_lbl_labels = Label.new()
	_lbl_path = Label.new()
	_lbl_uid = Label.new()
	_lbl_snippet_hdr = Label.new()
	_asset_key_edit = LineEdit.new()
	_asset_exts_edit = LineEdit.new()
	_asset_labels_edit = LineEdit.new()
	_asset_path_edit = LineEdit.new()
	_asset_uid_edit = LineEdit.new()
	_code_preview = LineEdit.new()
	_copy_btn = Button.new()
	_loc_btn = Button.new()

	_scale = AddressableEditorTheme.editor_scale()
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pad_sb: StyleBoxEmpty = StyleBoxEmpty.new()
	pad_sb.content_margin_left = AddressableEditorTheme.scaled(2.0, _scale)
	pad_sb.content_margin_right = AddressableEditorTheme.scaled(2.0, _scale)
	pad_sb.content_margin_top = AddressableEditorTheme.scaled(4.0, _scale)
	pad_sb.content_margin_bottom = AddressableEditorTheme.scaled(6.0, _scale)
	add_theme_stylebox_override("panel", pad_sb)

	var root_col: VBoxContainer = VBoxContainer.new()
	root_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_col.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	add_child(root_col)

	root_col.add_child(_make_category_bar(_header_icon, _title_label))

	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.add_theme_color_override("font_color", AddressableEditorTheme.color_muted())
	root_col.add_child(_empty_label)

	_build_group_panel()
	root_col.add_child(_group_box)

	_build_asset_panel()
	root_col.add_child(_asset_box)
	refresh_locale()
	call_deferred(&"_suppress_inspector_tail")


func _suppress_inspector_tail() -> void:
	var begin_box: Node = get_parent()
	if begin_box == null or begin_box.get_parent() == null:
		return
	var main_vbox: Node = begin_box.get_parent()
	if main_vbox.get_parent() == null or main_vbox.get_parent().get_class() != "EditorInspector":
		return
	for sib: Node in main_vbox.get_children():
		if sib != begin_box and sib is Control:
			(sib as Control).visible = false


func _make_category_bar(icon_rect: TextureRect, lbl: Label) -> PanelContainer:
	var bar: PanelContainer = PanelContainer.new()
	bar.add_theme_stylebox_override("panel", AddressableEditorTheme.make_category_header_style(_scale))
	var row: HBoxContainer = HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))
	if icon_rect != null:
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(icon_rect)
	lbl.add_theme_color_override("font_color", AddressableEditorTheme.color_strong())
	row.add_child(lbl)
	bar.add_child(row)
	return bar


func _build_group_panel() -> void:
	_group_box.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))

	_delivery_opt.item_selected.connect(func(_i: int) -> void: _emit_group_change())
	_add_prop_row(_group_box, _lbl_pack_mode, _delivery_opt)

	_policy_opt.item_selected.connect(func(_i: int) -> void: _emit_group_change())
	_add_prop_row(_group_box, _lbl_content, _policy_opt)

	_update_opt.item_selected.connect(func(_i: int) -> void: _emit_group_change())
	_add_prop_row(_group_box, _lbl_hot_update, _update_opt)

	_group_labels_edit.text_submitted.connect(func(_t: String) -> void: _emit_group_change())
	_group_labels_edit.focus_exited.connect(_emit_group_change)
	_add_prop_row(_group_box, _lbl_default_labels, _group_labels_edit)

	_group_box.add_child(_make_category_bar(null, _lbl_deps_hdr))

	_deps_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_deps_list_box.add_theme_constant_override("separation", AddressableEditorTheme.scaled(4.0, _scale))
	_group_box.add_child(_deps_list_box)


func _build_asset_panel() -> void:
	_asset_box.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))

	_asset_key_edit.text_submitted.connect(func(_t: String) -> void: _emit_asset_change())
	_asset_key_edit.focus_exited.connect(_emit_asset_change)
	_add_prop_row(_asset_box, _lbl_address, _asset_key_edit)

	_asset_exts_edit.placeholder_text = ".tscn, .tres, .png"
	_asset_exts_edit.text_submitted.connect(func(_t: String) -> void: _emit_asset_change())
	_asset_exts_edit.focus_exited.connect(_emit_asset_change)
	_asset_exts_row = _add_prop_row(_asset_box, _lbl_exts, _asset_exts_edit)

	_asset_labels_edit.text_submitted.connect(func(_t: String) -> void: _emit_asset_change())
	_asset_labels_edit.focus_exited.connect(_emit_asset_change)
	_add_prop_row(_asset_box, _lbl_labels, _asset_labels_edit)

	_asset_path_edit.editable = false
	_add_prop_row(_asset_box, _lbl_path, _asset_path_edit)

	_asset_uid_edit.editable = false
	_add_prop_row(_asset_box, _lbl_uid, _asset_uid_edit)

	_asset_box.add_child(_make_category_bar(null, _lbl_snippet_hdr))
	_code_preview.editable = false
	_asset_box.add_child(_code_preview)

	var btn_row: HBoxContainer = HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))
	AddressableEditorTheme.bind_icon(_copy_btn, &"ActionCopy")
	_copy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy_btn.pressed.connect(func() -> void: DisplayServer.clipboard_set(_cur_snippet))
	btn_row.add_child(_copy_btn)

	AddressableEditorTheme.bind_icon(_loc_btn, &"ShowInFileSystem")
	_loc_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_loc_btn.pressed.connect(func() -> void: locate_requested.emit(_asset_path_edit.text))
	btn_row.add_child(_loc_btn)
	_asset_box.add_child(btn_row)


func _add_prop_row(parent: VBoxContainer, lbl: Label, field: Control) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	lbl.custom_minimum_size = Vector2(AddressableEditorTheme.scaled(88.0, _scale), 0.0)
	lbl.add_theme_color_override("font_color", AddressableEditorTheme.color_font())
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.clip_contents = true
	row.add_child(lbl)
	row.add_child(field)
	parent.add_child(row)
	return row


## 按当前编辑器语言刷新全部标签与下拉选项并保留当前选中上下文。
func refresh_locale() -> void:
	_ensure_ui()
	_updating = true
	_empty_label.text = AddressableEditorI18n.t(&"sec.empty")
	_lbl_pack_mode.text = AddressableEditorI18n.t(&"lbl.pack_mode")
	_lbl_content.text = AddressableEditorI18n.t(&"lbl.content")
	_lbl_hot_update.text = AddressableEditorI18n.t(&"lbl.hot_update")
	_lbl_default_labels.text = AddressableEditorI18n.t(&"lbl.default_labels")
	_lbl_deps_hdr.text = AddressableEditorI18n.t(&"lbl.dependencies")

	var sel_deliv: int = maxi(0, _delivery_opt.selected)
	_delivery_opt.clear()
	_delivery_opt.add_item(AddressableEditorI18n.t(&"opt.remote"), 0)
	_delivery_opt.add_item(AddressableEditorI18n.t(&"opt.local"), 1)
	_delivery_opt.selected = mini(sel_deliv, 1)

	var sel_pol: int = maxi(0, _policy_opt.selected)
	_policy_opt.clear()
	_policy_opt.add_item(AddressableEditorI18n.t(&"opt.assets"), 0)
	_policy_opt.add_item(AddressableEditorI18n.t(&"opt.scripts"), 1)
	_policy_opt.selected = mini(sel_pol, 1)

	var sel_upd: int = maxi(0, _update_opt.selected)
	_update_opt.clear()
	_update_opt.add_item(AddressableEditorI18n.t(&"opt.hot_reload"), 0)
	_update_opt.add_item(AddressableEditorI18n.t(&"opt.restart"), 1)
	_update_opt.selected = sel_upd

	_lbl_address.text = AddressableEditorI18n.t(&"lbl.address")
	_lbl_exts.text = AddressableEditorI18n.t(&"lbl.extensions")
	_lbl_labels.text = AddressableEditorI18n.t(&"lbl.labels")
	_lbl_path.text = AddressableEditorI18n.t(&"lbl.path")
	_lbl_uid.text = AddressableEditorI18n.t(&"lbl.uid")
	_lbl_snippet_hdr.text = AddressableEditorI18n.t(&"lbl.snippet")
	_copy_btn.text = AddressableEditorI18n.t(&"btn.copy_code")
	_loc_btn.text = AddressableEditorI18n.t(&"btn.locate")
	_updating = false

	if _mode == "group" and _cur_group_ref != null:
		show_group(_cur_group_idx, _cur_group_ref, _cur_all_groups)
	elif _mode == "asset" and not _cur_asset_meta.is_empty():
		show_asset(_cur_asset_meta)
	else:
		show_empty()
#endregion


#region Public Render States
## 显示未选中任何项时的原生属性栏空状态。
func show_empty() -> void:
	_ensure_ui()
	_mode = "empty"
	_cur_group_idx = -1
	_cur_entry_idx = -1
	_cur_group_ref = null
	_cur_asset_meta.clear()
	_header_icon.texture = AddressableEditorTheme.icon(&"PackedDataContainer")
	_title_label.text = AddressableEditorI18n.t(&"sec.inspector")
	_empty_label.visible = true
	_group_box.visible = false
	_asset_box.visible = false


## 渲染当前选中分组的打包策略表单与前置依赖勾选列表。
func show_group(group_idx: int, grp: AddressableGroup, all_groups: Array[AddressableGroup]) -> void:
	_ensure_ui()
	if grp == null:
		show_empty()
		return
	_updating = true
	_mode = "group"
	_cur_group_idx = group_idx
	_cur_entry_idx = -1
	_cur_group_ref = grp
	_cur_all_groups = all_groups

	_header_icon.texture = AddressableEditorTheme.icon(&"PackedDataContainer")
	_title_label.text = AddressableEditorI18n.t(&"sec.group_fmt", [grp.group_id])
	_empty_label.visible = false
	_group_box.visible = true
	_asset_box.visible = false

	_delivery_opt.selected = 1 if grp.ship_in_base else 0
	_policy_opt.selected = 1 if grp.allows_scripts() else 0
	_update_opt.selected = 1 if (grp.ship_in_base or grp.requires_restart_on_update()) else 0
	_update_opt.disabled = grp.ship_in_base
	_group_labels_edit.text = ", ".join(grp.default_labels)

	for child: Node in _deps_list_box.get_children():
		child.free()
	var added_dep: int = 0
	for cand: AddressableGroup in all_groups:
		if cand.group_id == grp.group_id or cand.ship_in_base:
			continue
		var cb: CheckBox = CheckBox.new()
		cb.text = cand.group_id
		cb.button_pressed = grp.dependencies.has(cand.group_id)
		cb.toggled.connect(func(_v: bool) -> void: _emit_group_change())
		_deps_list_box.add_child(cb)
		added_dep += 1
	if added_dep == 0:
		var none_lbl: Label = Label.new()
		none_lbl.text = AddressableEditorI18n.t(&"lbl.no_deps")
		none_lbl.add_theme_color_override("font_color", AddressableEditorTheme.color_muted())
		_deps_list_box.add_child(none_lbl)
	_updating = false


## 渲染当前选中目录条目、资源条目或展开子文件的寻址属性与调用示例。
func show_asset(meta: Dictionary) -> void:
	_ensure_ui()
	_updating = true
	_mode = "asset"
	_cur_asset_meta = meta.duplicate()
	_cur_group_idx = int(meta.get("group_idx", -1))
	_cur_entry_idx = int(meta.get("entry_idx", -1))
	var kind: String = str(meta.get("kind", ""))
	var is_editable_entry: bool = kind == "entry"
	var is_folder: bool = bool(meta.get("is_folder", false))
	var key_str: String = str(meta.get("key", ""))
	var vpath: String = str(meta.get("path", ""))

	if is_folder:
		_header_icon.texture = AddressableEditorTheme.icon(&"Folder")
		_title_label.text = AddressableEditorI18n.t(&"sec.folder_entry")
	elif is_editable_entry:
		_header_icon.texture = AddressableEditorTheme.file_icon(vpath)
		_title_label.text = AddressableEditorI18n.t(&"sec.asset_entry")
	else:
		_header_icon.texture = AddressableEditorTheme.file_icon(vpath)
		_title_label.text = AddressableEditorI18n.t(&"sec.resolved_file")

	_empty_label.visible = false
	_group_box.visible = false
	_asset_box.visible = true

	_asset_key_edit.text = key_str
	_asset_key_edit.tooltip_text = key_str
	_asset_key_edit.editable = is_editable_entry
	if _asset_exts_row != null:
		_asset_exts_row.visible = is_editable_entry and is_folder
	_asset_exts_edit.text = str(meta.get("extensions", ""))
	_asset_exts_edit.editable = is_editable_entry and is_folder
	_asset_labels_edit.text = str(meta.get("labels", ""))
	_asset_labels_edit.editable = is_editable_entry
	_asset_path_edit.text = vpath
	_asset_path_edit.tooltip_text = vpath
	_asset_uid_edit.text = str(meta.get("uid", "")) if not str(meta.get("uid", "")).is_empty() else "—"

	_cur_snippet = build_code_snippet(
		key_str,
		vpath,
		is_folder,
		str(meta.get("group_id", "")),
		bool(meta.get("is_script", false))
	)
	_code_preview.text = _cur_snippet
	_code_preview.tooltip_text = _cur_snippet
	_updating = false


## 根据目标路径、条目类型与所属分组生成可直接复制使用的异步加载示例代码。
static func build_code_snippet(
	key_str: String,
	vpath: String,
	is_folder: bool,
	group_id: String = "",
	is_script: bool = false
) -> String:
	if is_folder or is_script:
		var target_group: String = group_id if not group_id.is_empty() else key_str
		return 'await Addressables.ensure_group_ready_async(&"%s")' % target_group
	if vpath.ends_with(".tscn"):
		return 'var node := await Addressables.instantiate_async(&"%s", self)' % key_str
	return 'var handle := await Addressables.load_async(&"%s", self)' % key_str
#endregion


#region Change Emitters
func _emit_group_change() -> void:
	if _updating or _cur_group_idx < 0:
		return
	var is_local: bool = _delivery_opt.selected == 1
	var allow_code: bool = _policy_opt.selected == 1
	var restart_req: bool = is_local or (_update_opt.selected == 1)
	var deps: PackedStringArray = PackedStringArray()
	for child: Node in _deps_list_box.get_children():
		if child is CheckBox and (child as CheckBox).button_pressed:
			deps.append((child as CheckBox).text)
	group_settings_edited.emit(_cur_group_idx, is_local, allow_code, restart_req, _group_labels_edit.text, deps)


func _emit_asset_change() -> void:
	if _updating or _cur_group_idx < 0 or _cur_entry_idx < 0 or not _asset_key_edit.editable:
		return
	asset_entry_edited.emit(
		_cur_group_idx,
		_cur_entry_idx,
		_asset_key_edit.text.strip_edges().trim_suffix("/"),
		_asset_labels_edit.text.strip_edges(),
		_asset_exts_edit.text.strip_edges()
	)
#endregion
