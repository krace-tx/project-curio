@tool
class_name AddressableWorkspaceView
extends VBoxContainer

## 编辑器顶栏 Addressables 全宽主屏工作区，属性详情联动右侧原生 Inspector Dock。
##
## 定位：主屏专注于全宽三层折叠分组树与底部依赖检查抽屉，选中任意分组或资源自动投射至右侧原生 Inspector。
## 核心流程：树行选中或右侧检视器编辑 -> 自动后台编译寻址目录 -> 双击条目直达左侧 FileSystemDock。
## 依赖边界：归属 addons/addressables/editor，仅在编辑器主屏视图挂载渲染。

#region Private Controls & State
var _scale: float = 1.0
var _new_btn: Button = null
var _auto_btn: Button = null
var _search_edit: LineEdit = null
var _status_icon: TextureRect = null
var _status_label: Label = null
var _audit_btn: Button = null
var _build_btn: Button = null
var _lang_btn: Button = null

var _group_tree: AddressableGroupTree = null
var _inspector_proxy: AddressableInspectorProxy = null

var _audit_panel: VBoxContainer = null
var _audit_title: Label = null
var _fix_shared_btn: Button = null
var _audit_tree: Tree = null

var _new_group_dialog: ConfirmationDialog = null
var _dlg_name_lbl: Label = null
var _new_group_id_edit: LineEdit = null
var _dlg_mode_lbl: Label = null
var _new_group_loc_opt: OptionButton = null
var _dlg_policy_lbl: Label = null
var _new_group_policy_opt: OptionButton = null

var _auto_group_dialog: ConfirmationDialog = null
var _auto_root_lbl: Label = null
var _auto_root_edit: LineEdit = null
var _auto_browse_btn: Button = null
var _auto_mode_lbl: Label = null
var _auto_mode_opt: OptionButton = null
var _auto_loc_lbl: Label = null
var _auto_loc_opt: OptionButton = null
var _auto_content_lbl: Label = null
var _auto_content_opt: OptionButton = null
var _auto_test_chk: CheckBox = null
var _auto_reset_chk: CheckBox = null
var _auto_root_picker: FileDialog = null

var _folder_dialog: FileDialog = null
var _file_dialog: FileDialog = null
var _build_dialog: AddressableBuildDialog = null

var _groups: Array[AddressableGroup] = []
var _preview_buckets: Dictionary = {}
var _settings: AddressableSettings = null
var _picker_group_idx: int = -1
var _selected_collapse_id: String = ""
var _is_building: bool = false
#endregion


#region Lifecycle & Hot-Reload Self-Healing
func _ready() -> void:
	set_process(true)
	_ensure_ui()


func _process(_delta: float) -> void:
	if _group_tree == null or not is_instance_valid(_group_tree) or not _group_tree.is_inside_tree():
		_ensure_ui()
		if visible:
			sync_inspector_on_open()


## 判断当前主工作区子节点与检视器代理在热重载后是否保持完整绑定。
func is_ui_healthy() -> bool:
	return is_instance_valid(_group_tree) and _group_tree.get_parent() != null and _inspector_proxy != null


func _ensure_ui() -> void:
	if is_ui_healthy():
		return
	for old_child: Node in get_children():
		remove_child(old_child)
		old_child.free()

	_new_btn = Button.new()
	_auto_btn = Button.new()
	_search_edit = LineEdit.new()
	_status_icon = TextureRect.new()
	_status_label = Label.new()
	_audit_btn = Button.new()
	_build_btn = Button.new()
	_lang_btn = Button.new()

	_group_tree = AddressableGroupTree.new()
	_inspector_proxy = AddressableInspectorProxy.new()

	_audit_panel = VBoxContainer.new()
	_audit_title = Label.new()
	_fix_shared_btn = Button.new()
	_audit_tree = Tree.new()

	_new_group_dialog = ConfirmationDialog.new()
	_dlg_name_lbl = Label.new()
	_new_group_id_edit = LineEdit.new()
	_dlg_mode_lbl = Label.new()
	_new_group_loc_opt = OptionButton.new()
	_dlg_policy_lbl = Label.new()
	_new_group_policy_opt = OptionButton.new()

	_auto_group_dialog = ConfirmationDialog.new()
	_auto_root_lbl = Label.new()
	_auto_root_edit = LineEdit.new()
	_auto_browse_btn = Button.new()
	_auto_mode_lbl = Label.new()
	_auto_mode_opt = OptionButton.new()
	_auto_loc_lbl = Label.new()
	_auto_loc_opt = OptionButton.new()
	_auto_content_lbl = Label.new()
	_auto_content_opt = OptionButton.new()
	_auto_test_chk = CheckBox.new()
	_auto_reset_chk = CheckBox.new()
	_auto_root_picker = FileDialog.new()

	_folder_dialog = FileDialog.new()
	_file_dialog = FileDialog.new()
	_build_dialog = AddressableBuildDialog.new()
	_settings = AddressableSettings.new()

	_scale = AddressableEditorTheme.editor_scale()
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)

	add_child(_build_toolbar())

	var body_pad: MarginContainer = MarginContainer.new()
	body_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var m: int = AddressableEditorTheme.scaled(4.0, _scale)
	body_pad.add_theme_constant_override("margin_left", m)
	body_pad.add_theme_constant_override("margin_top", m)
	body_pad.add_theme_constant_override("margin_right", m)
	body_pad.add_theme_constant_override("margin_bottom", m)
	add_child(body_pad)

	var v_split: VSplitContainer = VSplitContainer.new()
	v_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v_split.add_child(_group_tree)
	_build_audit_drawer()
	v_split.add_child(_audit_panel)
	body_pad.add_child(v_split)

	_wire_signals()
	_setup_dialogs()
	_apply_locale_texts()
	reload_workspace()


func _build_toolbar() -> PanelContainer:
	var bar_panel: PanelContainer = PanelContainer.new()
	bar_panel.add_theme_stylebox_override("panel", AddressableEditorTheme.make_toolbar_style(_scale))

	var bar: HBoxContainer = HBoxContainer.new()
	bar.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))
	bar_panel.add_child(bar)

	AddressableEditorTheme.style_toolbar_button(_new_btn)
	AddressableEditorTheme.bind_icon(_new_btn, &"Add")
	_new_btn.pressed.connect(_popup_new_group_dialog)
	bar.add_child(_new_btn)

	AddressableEditorTheme.style_toolbar_button(_auto_btn)
	AddressableEditorTheme.bind_icon(_auto_btn, &"Tools")
	_auto_btn.pressed.connect(_popup_auto_group_dialog)
	bar.add_child(_auto_btn)

	bar.add_child(VSeparator.new())

	_search_edit.clear_button_enabled = true
	_search_edit.right_icon = AddressableEditorTheme.icon(&"Search")
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.text_changed.connect(func(_t: String) -> void: _refresh_tree_only())
	bar.add_child(_search_edit)

	var stat_row: HBoxContainer = HBoxContainer.new()
	stat_row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(5.0, _scale))
	_status_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_status_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stat_row.add_child(_status_icon)
	_status_label.add_theme_color_override("font_color", AddressableEditorTheme.color_muted())
	stat_row.add_child(_status_label)
	bar.add_child(stat_row)

	bar.add_child(VSeparator.new())

	AddressableEditorTheme.style_toolbar_button(_audit_btn)
	AddressableEditorTheme.bind_icon(_audit_btn, &"StatusSuccess")
	_audit_btn.toggle_mode = true
	_audit_btn.toggled.connect(func(on: bool) -> void: _audit_panel.visible = on)
	bar.add_child(_audit_btn)

	AddressableEditorTheme.style_toolbar_button(_build_btn)
	AddressableEditorTheme.bind_icon(_build_btn, &"Bake")
	_build_btn.pressed.connect(_on_build_packs)
	bar.add_child(_build_btn)

	AddressableEditorTheme.style_toolbar_button(_lang_btn)
	_lang_btn.pressed.connect(_on_toggle_language)
	bar.add_child(_lang_btn)

	return bar_panel


func _build_audit_drawer() -> void:
	_audit_panel.visible = false
	_audit_panel.custom_minimum_size = Vector2(0.0, AddressableEditorTheme.scaled(148.0, _scale))
	_audit_panel.add_theme_constant_override("separation", AddressableEditorTheme.scaled(4.0, _scale))

	var top: HBoxContainer = HBoxContainer.new()
	top.add_theme_constant_override("separation", AddressableEditorTheme.scaled(6.0, _scale))
	_audit_title.add_theme_color_override("font_color", AddressableEditorTheme.color_strong())
	_audit_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_audit_title)

	AddressableEditorTheme.style_toolbar_button(_fix_shared_btn)
	AddressableEditorTheme.bind_icon(_fix_shared_btn, &"Tools")
	_fix_shared_btn.visible = false
	_fix_shared_btn.pressed.connect(_on_auto_fix_issues)
	top.add_child(_fix_shared_btn)

	var close_btn: Button = Button.new()
	AddressableEditorTheme.style_toolbar_button(close_btn)
	AddressableEditorTheme.bind_icon(close_btn, &"Close")
	close_btn.pressed.connect(func() -> void:
		_audit_panel.visible = false
		_audit_btn.button_pressed = false
	)
	top.add_child(close_btn)
	_audit_panel.add_child(top)

	var well: PanelContainer = PanelContainer.new()
	well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	well.add_theme_stylebox_override("panel", AddressableEditorTheme.make_tree_well_style(_scale))
	_audit_tree.columns = 3
	_audit_tree.select_mode = Tree.SELECT_ROW
	_audit_tree.hide_root = true
	_audit_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_audit_tree.set_column_titles_visible(true)
	_audit_tree.set_column_expand(0, false)
	_audit_tree.set_column_custom_minimum_width(0, AddressableEditorTheme.scaled(84.0, _scale))
	_audit_tree.set_column_expand(1, false)
	_audit_tree.set_column_custom_minimum_width(1, AddressableEditorTheme.scaled(168.0, _scale))
	_audit_tree.set_column_expand(2, true)
	_audit_tree.item_activated.connect(_on_audit_item_activated)
	well.add_child(_audit_tree)
	_audit_panel.add_child(well)


func _wire_signals() -> void:
	_group_tree.selection_changed.connect(_on_tree_selection)
	_group_tree.add_entry_requested.connect(_on_open_picker)
	_group_tree.paths_dropped.connect(_on_paths_added)
	_group_tree.delete_group_requested.connect(_on_delete_group)
	_group_tree.remove_entry_requested.connect(_on_remove_entry)
	_group_tree.locate_path_requested.connect(_locate_in_filesystem)
	_group_tree.copy_snippet_requested.connect(
		func(k: String, p: String, is_dir: bool, gid: String, is_script: bool) -> void:
			DisplayServer.clipboard_set(AddressableDetailDrawer.build_code_snippet(k, p, is_dir, gid, is_script))
	)
	_inspector_proxy.group_settings_edited.connect(_on_group_settings_edited)
	_inspector_proxy.asset_entry_edited.connect(_on_entry_edited)
	_inspector_proxy.locate_requested.connect(_locate_in_filesystem)


func _setup_dialogs() -> void:
	var form: VBoxContainer = VBoxContainer.new()
	form.custom_minimum_size = Vector2(AddressableEditorTheme.scaled(320.0, _scale), 0.0)
	form.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	_new_group_id_edit.placeholder_text = "chapter_01"
	_add_dialog_row(form, _dlg_name_lbl, _new_group_id_edit)
	_new_group_loc_opt.item_selected.connect(func(idx: int) -> void:
		if idx == 1:
			_new_group_policy_opt.selected = 1
	)
	_add_dialog_row(form, _dlg_mode_lbl, _new_group_loc_opt)
	_add_dialog_row(form, _dlg_policy_lbl, _new_group_policy_opt)
	_new_group_dialog.add_child(form)
	_new_group_dialog.confirmed.connect(_on_confirm_create_group)
	add_child(_new_group_dialog)

	var auto_form: VBoxContainer = VBoxContainer.new()
	auto_form.custom_minimum_size = Vector2(AddressableEditorTheme.scaled(360.0, _scale), 0.0)
	auto_form.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	var root_row: HBoxContainer = HBoxContainer.new()
	root_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(4.0, _scale))
	_auto_root_edit.text = "res://src/"
	_auto_root_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_row.add_child(_auto_root_edit)
	AddressableEditorTheme.bind_icon(_auto_browse_btn, &"Folder")
	_auto_browse_btn.pressed.connect(func() -> void: _auto_root_picker.popup_centered_ratio(0.6))
	root_row.add_child(_auto_browse_btn)
	_add_dialog_row(auto_form, _auto_root_lbl, root_row)
	_add_dialog_row(auto_form, _auto_mode_lbl, _auto_mode_opt)
	_add_dialog_row(auto_form, _auto_loc_lbl, _auto_loc_opt)
	_add_dialog_row(auto_form, _auto_content_lbl, _auto_content_opt)

	var chk_row: HBoxContainer = HBoxContainer.new()
	chk_row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(16.0, _scale))
	_auto_test_chk.button_pressed = true
	chk_row.add_child(_auto_test_chk)
	_auto_reset_chk.button_pressed = true
	chk_row.add_child(_auto_reset_chk)
	auto_form.add_child(chk_row)
	_auto_group_dialog.add_child(auto_form)
	_auto_group_dialog.confirmed.connect(_on_confirm_auto_group)
	add_child(_auto_group_dialog)

	_auto_root_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_auto_root_picker.access = FileDialog.ACCESS_RESOURCES
	_auto_root_picker.dir_selected.connect(func(d: String) -> void: _auto_root_edit.text = d)
	add_child(_auto_root_picker)

	_folder_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_folder_dialog.access = FileDialog.ACCESS_RESOURCES
	_folder_dialog.dir_selected.connect(func(d: String) -> void: _on_paths_added(_picker_group_idx, PackedStringArray([d])))
	add_child(_folder_dialog)

	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_file_dialog.access = FileDialog.ACCESS_RESOURCES
	_file_dialog.files_selected.connect(func(fs: PackedStringArray) -> void: _on_paths_added(_picker_group_idx, fs))
	add_child(_file_dialog)
	add_child(_build_dialog)


func _add_dialog_row(parent: VBoxContainer, lbl: Label, field: Control) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", AddressableEditorTheme.scaled(8.0, _scale))
	lbl.custom_minimum_size = Vector2(AddressableEditorTheme.scaled(84.0, _scale), 0.0)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	row.add_child(field)
	parent.add_child(row)


func _apply_locale_texts() -> void:
	_new_btn.text = AddressableEditorI18n.t(&"btn.new_group")
	_auto_btn.text = AddressableEditorI18n.t(&"btn.auto_group")
	_search_edit.placeholder_text = AddressableEditorI18n.t(&"ph.filter")
	_build_btn.text = AddressableEditorI18n.t(&"btn.build")
	_lang_btn.text = AddressableEditorI18n.t(&"btn.lang_switch")
	_audit_title.text = AddressableEditorI18n.t(&"sec.analyze")
	_fix_shared_btn.text = AddressableEditorI18n.t(&"btn.extract_shared")
	_audit_tree.set_column_title(0, AddressableEditorI18n.t(&"col.severity"))
	_audit_tree.set_column_title(1, AddressableEditorI18n.t(&"col.rule"))
	_audit_tree.set_column_title(2, AddressableEditorI18n.t(&"col.detail"))

	_new_group_dialog.title = AddressableEditorI18n.t(&"dlg.new_group_title")
	_new_group_dialog.ok_button_text = AddressableEditorI18n.t(&"dlg.ok")
	_new_group_dialog.cancel_button_text = AddressableEditorI18n.t(&"dlg.cancel")
	_dlg_name_lbl.text = AddressableEditorI18n.t(&"lbl.group_name")
	_dlg_mode_lbl.text = AddressableEditorI18n.t(&"lbl.pack_mode")
	_dlg_policy_lbl.text = AddressableEditorI18n.t(&"lbl.content")
	_new_group_loc_opt.clear()
	_new_group_loc_opt.add_item(AddressableEditorI18n.t(&"opt.remote"), 0)
	_new_group_loc_opt.add_item(AddressableEditorI18n.t(&"opt.local"), 1)
	_new_group_policy_opt.clear()
	_new_group_policy_opt.add_item(AddressableEditorI18n.t(&"opt.assets"), 0)
	_new_group_policy_opt.add_item(AddressableEditorI18n.t(&"opt.scripts"), 1)

	_auto_group_dialog.title = AddressableEditorI18n.t(&"dlg.auto_group_title")
	_auto_group_dialog.ok_button_text = AddressableEditorI18n.t(&"dlg.run")
	_auto_group_dialog.cancel_button_text = AddressableEditorI18n.t(&"dlg.cancel")
	_auto_root_lbl.text = AddressableEditorI18n.t(&"lbl.scan_root")
	_auto_mode_lbl.text = AddressableEditorI18n.t(&"lbl.group_mode")
	_auto_loc_lbl.text = AddressableEditorI18n.t(&"lbl.pack_mode")
	_auto_content_lbl.text = AddressableEditorI18n.t(&"lbl.content")
	_auto_test_chk.text = AddressableEditorI18n.t(&"lbl.include_test")
	_auto_reset_chk.text = AddressableEditorI18n.t(&"lbl.reset_groups")

	var cur_mode: int = maxi(0, _auto_mode_opt.selected)
	_auto_mode_opt.clear()
	_auto_mode_opt.add_item(AddressableEditorI18n.t(&"opt.mode_arch"), AddressableAutoGrouper.GroupMode.ARCHITECTURE)
	_auto_mode_opt.add_item(AddressableEditorI18n.t(&"opt.mode_top"), AddressableAutoGrouper.GroupMode.TOP_FOLDERS)
	_auto_mode_opt.add_item(AddressableEditorI18n.t(&"opt.mode_sub"), AddressableAutoGrouper.GroupMode.SUB_FOLDERS)
	_auto_mode_opt.add_item(AddressableEditorI18n.t(&"opt.mode_single"), AddressableAutoGrouper.GroupMode.SINGLE_GROUP)
	_auto_mode_opt.selected = mini(cur_mode, 3)

	var cur_loc: int = maxi(0, _auto_loc_opt.selected)
	_auto_loc_opt.clear()
	_auto_loc_opt.add_item(AddressableEditorI18n.t(&"opt.auto"), AddressableAutoGrouper.LocationOption.AUTO)
	_auto_loc_opt.add_item(AddressableEditorI18n.t(&"opt.local"), AddressableAutoGrouper.LocationOption.LOCAL)
	_auto_loc_opt.add_item(AddressableEditorI18n.t(&"opt.remote"), AddressableAutoGrouper.LocationOption.REMOTE)
	_auto_loc_opt.selected = mini(cur_loc, 2)

	var cur_cnt: int = maxi(0, _auto_content_opt.selected)
	_auto_content_opt.clear()
	_auto_content_opt.add_item(AddressableEditorI18n.t(&"opt.auto"), AddressableAutoGrouper.ContentOption.AUTO)
	_auto_content_opt.add_item(AddressableEditorI18n.t(&"opt.scripts"), AddressableAutoGrouper.ContentOption.SCRIPTS)
	_auto_content_opt.add_item(AddressableEditorI18n.t(&"opt.assets"), AddressableAutoGrouper.ContentOption.ASSETS)
	_auto_content_opt.selected = mini(cur_cnt, 2)

	_group_tree.refresh_column_titles()
	_inspector_proxy.refresh_locale()
	if is_instance_valid(_build_dialog):
		_build_dialog.refresh_locale()
#endregion


#region Auto-Sync & Right-Dock Inspector Presentation
## 编译最新寻址目录、按内存实时展开主树并执行跨包依赖静态检查。
func reload_workspace() -> void:
	_ensure_ui()
	_settings = AddressableSettings.load_or_default()
	AddressableCatalogCompiler.compile_all(AddressableEnums.DEFAULT_GROUPS_DIR, _settings)
	Addressables.reload_catalog()
	_groups = AddressableCatalogCompiler.load_all_groups()
	var preview: Dictionary = AddressableCatalogCompiler.preview_groups(_groups)
	_preview_buckets = preview.get("buckets", {}) as Dictionary
	var totals: Vector2i = _group_tree.render_groups(_groups, _preview_buckets, _search_edit.text, _selected_collapse_id)
	_refresh_audit_state(totals)


## 切换进入 Addressables 主屏时自动将当前选中项或首分组投射至右侧 Inspector Dock。
func sync_inspector_on_open() -> void:
	_ensure_ui()
	if _groups.is_empty():
		_inspector_proxy.set_empty_state()
	elif _inspector_proxy.mode == "empty":
		_selected_collapse_id = "group:" + _groups[0].group_id
		_group_tree.render_groups(_groups, _preview_buckets, _search_edit.text, _selected_collapse_id)
		_inspector_proxy.set_group_state(0, _groups[0], _groups)
	_present_in_right_inspector()


func _present_in_right_inspector() -> void:
	if not Engine.is_editor_hint() or not visible:
		return
	var insp: EditorInspector = EditorInterface.get_inspector()
	if insp == null:
		return
	var dock_node: Node = insp.get_parent()
	while dock_node != null and not (dock_node.get_parent() is TabContainer):
		dock_node = dock_node.get_parent()
	if dock_node != null and dock_node.get_parent() is TabContainer:
		(dock_node.get_parent() as TabContainer).current_tab = dock_node.get_index()
	if insp.get_edited_object() != _inspector_proxy or not _inspector_proxy.has_live_drawer():
		EditorInterface.inspect_object(null)
		EditorInterface.inspect_object(_inspector_proxy, "", true)
	else:
		_inspector_proxy.sync_drawer()


func _refresh_tree_only() -> void:
	_group_tree.render_groups(_groups, _preview_buckets, _search_edit.text, _selected_collapse_id)


func _refresh_audit_state(totals: Vector2i) -> void:
	var report: Dictionary = AddressableAnalyzer.analyze_project()
	var issues: Array = report.get("issues", [])
	var err_cnt: int = int(report.get("error_count", 0))
	var warn_cnt: int = int(report.get("warn_count", 0))
	var total_issues: int = err_cnt + warn_cnt
	_render_audit_rows(issues)
	_fix_shared_btn.visible = warn_cnt > 0

	var summary: String = AddressableEditorI18n.t(&"fmt.summary", [
		_groups.size(),
		totals.x,
		AddressableEditorTheme.format_bytes(totals.y),
	])
	_audit_btn.text = (
		AddressableEditorI18n.t(&"btn.analyze_cnt", [total_issues])
		if total_issues > 0
		else AddressableEditorI18n.t(&"btn.analyze")
	)

	if err_cnt > 0:
		_set_status(AddressableEditorTheme.color_err(), &"StatusError", summary)
		_audit_btn.icon = AddressableEditorTheme.icon(&"StatusError")
		_audit_panel.visible = true
		_audit_btn.button_pressed = true
	elif warn_cnt > 0:
		_set_status(AddressableEditorTheme.color_warn(), &"StatusWarning", summary)
		_audit_btn.icon = AddressableEditorTheme.icon(&"StatusWarning")
	else:
		_set_status(AddressableEditorTheme.color_muted(), &"StatusSuccess", summary)
		_audit_btn.icon = AddressableEditorTheme.icon(&"StatusSuccess")


func _render_audit_rows(issues: Array) -> void:
	_audit_tree.clear()
	var root: TreeItem = _audit_tree.create_item()
	if issues.is_empty():
		var ok_row: TreeItem = _audit_tree.create_item(root)
		ok_row.set_text(0, AddressableEditorI18n.t(&"sev.ok"))
		ok_row.set_icon(0, AddressableEditorTheme.icon(&"StatusSuccess"))
		ok_row.set_custom_color(0, AddressableEditorTheme.color_ok())
		ok_row.set_text(1, AddressableEditorI18n.t(&"msg.clean_rule"))
		ok_row.set_text(2, AddressableEditorI18n.t(&"msg.clean_detail"))
		ok_row.set_custom_color(2, AddressableEditorTheme.color_muted())
		return
	for raw: Variant in issues:
		var item: Dictionary = raw as Dictionary
		var is_err: bool = str(item.get("severity", "")) == AddressableAnalyzer.SEVERITY_ERROR
		var row: TreeItem = _audit_tree.create_item(root)
		row.set_text(0, AddressableEditorI18n.t(&"sev.err" if is_err else &"sev.warn"))
		row.set_icon(0, AddressableEditorTheme.icon(&"StatusError" if is_err else &"StatusWarning"))
		row.set_custom_color(0, AddressableEditorTheme.color_err() if is_err else AddressableEditorTheme.color_warn())
		row.set_text(1, str(item.get("kind", "")))
		var detail_msg: String = str(item.get("message", ""))
		row.set_text(2, detail_msg)
		row.set_tooltip_text(2, detail_msg)
		var src_p: String = str(item.get("source", ""))
		var tgt_p: String = str(item.get("target", ""))
		row.set_metadata(0, src_p if src_p.begins_with("res://") else tgt_p)


func _set_status(text_col: Color, icon_name: StringName, text_val: String) -> void:
	_status_icon.texture = AddressableEditorTheme.icon(icon_name)
	_status_label.text = text_val
	_status_label.add_theme_color_override("font_color", text_col)
#endregion


#region Mutation & Navigation Handlers
func _on_toggle_language() -> void:
	AddressableEditorI18n.toggle_locale()
	_apply_locale_texts()
	reload_workspace()


func _on_tree_selection(meta: Dictionary) -> void:
	_selected_collapse_id = str(meta.get("collapse_id", ""))
	var kind: String = str(meta.get("kind", ""))
	var g_idx: int = int(meta.get("group_idx", -1))
	if kind == "group" and g_idx >= 0 and g_idx < _groups.size():
		_inspector_proxy.set_group_state(g_idx, _groups[g_idx], _groups)
	else:
		_inspector_proxy.set_asset_state(meta)
	_present_in_right_inspector()


func _on_audit_item_activated() -> void:
	var sel: TreeItem = _audit_tree.get_selected()
	if sel != null and sel.get_metadata(0) is String:
		var vpath: String = sel.get_metadata(0) as String
		if vpath.begins_with("res://"):
			_locate_in_filesystem(vpath)


func _popup_new_group_dialog() -> void:
	_new_group_id_edit.clear()
	_new_group_loc_opt.selected = 0
	_new_group_policy_opt.selected = 0
	_new_group_dialog.popup_centered()
	_new_group_id_edit.grab_focus()


func _popup_auto_group_dialog() -> void:
	_auto_group_dialog.popup_centered()


func _on_confirm_auto_group() -> void:
	var res: Dictionary = AddressableAutoGrouper.auto_group_project(
		_auto_root_edit.text,
		maxi(0, _auto_mode_opt.selected),
		maxi(0, _auto_loc_opt.selected),
		maxi(0, _auto_content_opt.selected),
		_auto_test_chk.button_pressed,
		_auto_reset_chk.button_pressed
	)
	_inspector_proxy.set_empty_state()
	reload_workspace()
	if not _groups.is_empty():
		_selected_collapse_id = "group:" + _groups[0].group_id
		_group_tree.render_groups(_groups, _preview_buckets, _search_edit.text, _selected_collapse_id)
		_inspector_proxy.set_group_state(0, _groups[0], _groups)
	_present_in_right_inspector()
	if bool(res.get("ok", false)):
		_set_status(
			AddressableEditorTheme.color_ok(),
			&"StatusSuccess",
			AddressableEditorI18n.t(&"status.auto_ok", [int(res.get("group_count", 0))])
		)
	_scan_fs()


func _on_confirm_create_group() -> void:
	var gid: String = _new_group_id_edit.text.strip_edges().to_lower()
	if gid.is_empty() or gid == "base":
		return
	var grp: AddressableGroup = AddressableGroup.new()
	grp.group_id = gid
	var is_local: bool = _new_group_loc_opt.selected == 1
	grp.ship_in_base = is_local
	grp.stage = AddressableEnums.BuildStage.BOOT if is_local else AddressableEnums.BuildStage.ON_DEMAND
	grp.restart_required = is_local
	grp.content_policy = (
		AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		if _new_group_policy_opt.selected == 1
		else AddressableEnums.ContentPolicy.ASSETS_ONLY
	)
	AddressableCatalogCompiler.save_group(grp)
	_selected_collapse_id = "group:" + gid
	reload_workspace()
	var idx: int = _find_group_index(gid)
	if idx >= 0:
		_inspector_proxy.set_group_state(idx, _groups[idx], _groups)
		_present_in_right_inspector()
	_scan_fs()


func _on_delete_group(g_idx: int) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	var gid: String = _groups[g_idx].group_id
	var fpath: String = AddressableEnums.DEFAULT_GROUPS_DIR.path_join(gid + ".tres")
	if FileAccess.file_exists(fpath):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(fpath))
	_inspector_proxy.set_empty_state()
	reload_workspace()
	_present_in_right_inspector()
	_scan_fs()


func _on_open_picker(g_idx: int, as_folder: bool) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	_picker_group_idx = g_idx
	if as_folder:
		_folder_dialog.popup_centered_ratio(0.6)
	else:
		_file_dialog.popup_centered_ratio(0.6)


func _on_paths_added(g_idx: int, paths: PackedStringArray) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	var grp: AddressableGroup = _groups[g_idx]
	for p: String in paths:
		if p.is_empty():
			continue
		var is_dir: bool = p.ends_with("/") or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(p))
		if AddressableCatalogCompiler.path_contains_scripts(p):
			grp.content_policy = AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		grp.add_or_update_path(p, is_dir)
	AddressableCatalogCompiler.save_group(grp)
	reload_workspace()
	_scan_fs()


func _on_remove_entry(g_idx: int, e_idx: int) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	var grp: AddressableGroup = _groups[g_idx]
	if e_idx >= 0 and e_idx < grp.entries.size():
		grp.entries.remove_at(e_idx)
		AddressableCatalogCompiler.save_group(grp)
		reload_workspace()
		_inspector_proxy.set_group_state(g_idx, _groups[g_idx], _groups)


func _on_entry_edited(g_idx: int, e_idx: int, new_key: String, new_labels: String, new_exts: String) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	var grp: AddressableGroup = _groups[g_idx]
	if e_idx < 0 or e_idx >= grp.entries.size():
		return
	var entry: AddressableEntry = grp.entries[e_idx]
	if not new_key.is_empty():
		entry.address_key = new_key
	entry.labels = _split_csv(new_labels)
	if entry.is_folder:
		entry.include_extensions = new_exts
	AddressableCatalogCompiler.save_group(grp)
	reload_workspace()


func _on_group_settings_edited(
	g_idx: int,
	is_local: bool,
	allow_scripts: bool,
	restart_req: bool,
	default_labels: String,
	deps: PackedStringArray
) -> void:
	if g_idx < 0 or g_idx >= _groups.size():
		return
	var grp: AddressableGroup = _groups[g_idx]
	grp.ship_in_base = is_local
	grp.stage = AddressableEnums.BuildStage.BOOT if is_local else AddressableEnums.BuildStage.ON_DEMAND
	grp.content_policy = (
		AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		if allow_scripts
		else AddressableEnums.ContentPolicy.ASSETS_ONLY
	)
	grp.restart_required = restart_req
	grp.default_labels = _split_csv(default_labels)
	grp.dependencies = deps
	AddressableCatalogCompiler.save_group(grp)
	reload_workspace()
	_inspector_proxy.set_group_state(g_idx, _groups[g_idx], _groups)


func _on_auto_fix_issues() -> void:
	AddressableAnalyzer.extract_shared_group(AddressableEnums.DEFAULT_GROUPS_DIR, _settings)
	reload_workspace()
	_scan_fs()


func _on_build_packs() -> void:
	if _is_building:
		return
	_ensure_ui()
	_is_building = true
	_build_btn.disabled = true
	_build_btn.text = AddressableEditorI18n.t(&"status.build_running")
	_set_status(AddressableEditorTheme.color_accent(), &"Reload", AddressableEditorI18n.t(&"status.build_running"))
	if is_inside_tree():
		await get_tree().process_frame
		await get_tree().process_frame

	var t0: int = Time.get_ticks_msec()
	var res: Dictionary = (
		AddressableShieldBackend.build_encrypted_packs()
		if AddressableShieldBackend.is_available()
		else AddressablePckBackend.build_packs()
	)
	var elapsed_ms: int = Time.get_ticks_msec() - t0
	_build_btn.disabled = false
	_build_btn.text = AddressableEditorI18n.t(&"btn.build")
	_is_building = false

	var show_popup: bool = is_inside_tree() and Engine.is_editor_hint()
	if bool(res.get("ok", false)):
		var pack_cnt: int = _build_dialog.present_result(res, show_popup)
		var ok_msg: String = AddressableEditorI18n.t(&"status.build_ok", [pack_cnt, elapsed_ms])
		_set_status(AddressableEditorTheme.color_ok(), &"StatusSuccess", ok_msg)
		var out_dir: String = str(res.get("output_dir", res.get("manifest_path", "")))
		print_rich("[color=green][Addressables][/color] %s -> %s" % [ok_msg, out_dir])
	else:
		reload_workspace()
		var err_str: String = str(res.get("error", ""))
		var err_msg: String = AddressableEditorI18n.t(&"status.build_err", [err_str])
		_set_status(AddressableEditorTheme.color_err(), &"StatusError", err_msg)
		_build_dialog.present_result(res, show_popup)
		push_error("[Addressables] " + err_msg)


static func _split_csv(raw: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for part: String in raw.split(",", false):
		var clean: String = part.strip_edges()
		if not clean.is_empty() and not out.has(clean):
			out.append(clean)
	return out


func _find_group_index(gid: String) -> int:
	for i: int in range(_groups.size()):
		if _groups[i].group_id == gid:
			return i
	return -1


## 激活编辑器左侧 FileSystem 页签并跳转高亮指定文件或目录路径。
func _locate_in_filesystem(vpath: String) -> void:
	if not Engine.is_editor_hint() or vpath.is_empty():
		return
	var clean: String = vpath.trim_suffix("/")
	var abs_path: String = ProjectSettings.globalize_path(clean)
	var is_dir: bool = DirAccess.dir_exists_absolute(abs_path)
	if not is_dir and not FileAccess.file_exists(clean) and not ResourceLoader.exists(clean):
		return
	var fsd: FileSystemDock = EditorInterface.get_file_system_dock()
	if fsd == null:
		return
	var parent_tabs: TabContainer = fsd.get_parent() as TabContainer
	if parent_tabs != null:
		parent_tabs.current_tab = fsd.get_index()
	fsd.navigate_to_path((clean + "/") if is_dir else clean)


func _scan_fs() -> void:
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
#endregion
