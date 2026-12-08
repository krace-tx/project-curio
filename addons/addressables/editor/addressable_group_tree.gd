@tool
class_name AddressableGroupTree
extends PanelContainer

## 原生 Godot 风格三层折叠寻址资产树，支持目录折叠展开、单击检视详情与双击定位。
##
## 定位：以「分组 -> 目录或资源条目 -> 展开子文件」六列结构呈现分包四象限策略、纯路径、标签与字节体积。
## 核心流程：render_groups 重建三层树与容量统计 -> 单击任意行同步右侧检视器详情 -> 双击分组或目录切换展开折叠，双击单文件定位文件树。
## 依赖边界：归属 addons/addressables/editor，零类级内联控件构造，支持编辑器脚本热重载自愈重建。

#region Signals
## 选中分组或资源行变化时发射，携带节点元数据字典。
signal selection_changed(node_meta: Dictionary)
## 请求向指定分组添加目录或文件条目。
signal add_entry_requested(group_idx: int, as_folder: bool)
## 请求将从文件系统面板拖入的路径加入指定分组。
signal paths_dropped(group_idx: int, paths: PackedStringArray)
## 请求删除指定分组。
signal delete_group_requested(group_idx: int)
## 请求从指定分组移除条目。
signal remove_entry_requested(group_idx: int, entry_idx: int)
## 请求在编辑器左侧文件系统中高亮定位目标路径。
signal locate_path_requested(vpath: String)
## 请求复制异步加载示例代码至剪贴板。
signal copy_snippet_requested(address_key: String, vpath: String, is_folder: bool, group_id: String, is_script: bool)
#endregion


#region Constants
const _BTN_ADD_DIR: int = 1
const _BTN_ADD_FILE: int = 2
const _BTN_LOCATE: int = 3
const _BTN_REMOVE: int = 4

const _MENU_TOGGLE_FOLD: int = 9
const _MENU_ADD_DIR: int = 10
const _MENU_ADD_FILE: int = 11
const _MENU_COPY_KEY: int = 12
const _MENU_COPY_CODE: int = 13
const _MENU_LOCATE: int = 14
const _MENU_REMOVE: int = 15
#endregion


#region Private Controls & State
var _tree: Tree = null
var _ctx_menu: PopupMenu = null
var _scale: float = 1.0
var _collapsed_keys: Dictionary = {}
var _context_meta: Dictionary = {}
#endregion


#region Lifecycle & Hot-Reload Self-Healing
func _ready() -> void:
	_ensure_ui()


func _ensure_ui() -> void:
	if is_instance_valid(_tree) and _tree.get_parent() == self and is_instance_valid(_ctx_menu):
		return
	for old_child: Node in get_children():
		remove_child(old_child)
		old_child.free()

	_scale = AddressableEditorTheme.editor_scale()
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_stylebox_override("panel", AddressableEditorTheme.make_tree_well_style(_scale))

	_tree = Tree.new()
	add_child(_tree)
	_ctx_menu = PopupMenu.new()
	_ctx_menu.id_pressed.connect(_on_ctx_menu_action)
	add_child(_ctx_menu)
	_configure_tree()


func _configure_tree() -> void:
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.columns = 6
	_tree.select_mode = Tree.SELECT_ROW
	_tree.hide_root = true
	_tree.allow_reselect = true
	_tree.allow_rmb_select = true
	_tree.set_column_titles_visible(true)
	refresh_column_titles()

	_tree.set_column_expand(0, true)
	_tree.set_column_expand_ratio(0, 5)
	_tree.set_column_custom_minimum_width(0, AddressableEditorTheme.scaled(210.0, _scale))
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, AddressableEditorTheme.scaled(136.0, _scale))
	_tree.set_column_expand(2, true)
	_tree.set_column_expand_ratio(2, 4)
	_tree.set_column_custom_minimum_width(2, AddressableEditorTheme.scaled(180.0, _scale))
	_tree.set_column_expand(3, false)
	_tree.set_column_custom_minimum_width(3, AddressableEditorTheme.scaled(110.0, _scale))
	_tree.set_column_expand(4, false)
	_tree.set_column_custom_minimum_width(4, AddressableEditorTheme.scaled(146.0, _scale))
	_tree.set_column_title_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
	_tree.set_column_expand(5, false)
	_tree.set_column_custom_minimum_width(5, AddressableEditorTheme.scaled(76.0, _scale))
	_tree.add_theme_constant_override("v_separation", AddressableEditorTheme.scaled(4.0, _scale))

	_tree.item_selected.connect(_on_item_selected)
	_tree.item_activated.connect(_on_item_activated)
	_tree.item_collapsed.connect(_on_item_collapsed)
	_tree.button_clicked.connect(_on_button_clicked)
	_tree.item_mouse_selected.connect(_on_item_mouse_selected)
	_tree.set_drag_forwarding(Callable(), _can_drop_data_fw, _drop_data_fw)


## 按当前编辑器语言刷新树表列标题。
func refresh_column_titles() -> void:
	_ensure_ui()
	_tree.set_column_title(0, AddressableEditorI18n.t(&"col.address"))
	_tree.set_column_title(1, AddressableEditorI18n.t(&"col.policy"))
	_tree.set_column_title(2, AddressableEditorI18n.t(&"col.path"))
	_tree.set_column_title(3, AddressableEditorI18n.t(&"col.labels"))
	_tree.set_column_title(4, AddressableEditorI18n.t(&"col.size"))
	_tree.set_column_title(5, "")
#endregion


#region Rendering
## 按当前分组列表、内存预览分桶与过滤关键字重绘三层资产树，返回总文件数与总字节数。
func render_groups(
	groups: Array[AddressableGroup],
	group_buckets: Dictionary,
	filter_text: String,
	keep_selection_id: String = ""
) -> Vector2i:
	_ensure_ui()
	refresh_column_titles()
	_tree.clear()
	var root: TreeItem = _tree.create_item()
	var query: String = filter_text.strip_edges().to_lower()
	var total_files: int = 0
	var total_bytes: int = 0

	for g_idx: int in range(groups.size()):
		var grp: AddressableGroup = groups[g_idx]
		var entries_in_group: Array = group_buckets.get(grp.group_id, []) as Array
		var stats: Vector2i = _calc_bucket_stats(entries_in_group)
		total_files += stats.x
		total_bytes += stats.y
		_build_group_branch(root, grp, g_idx, entries_in_group, stats, query, keep_selection_id)
	return Vector2i(total_files, total_bytes)


func _build_group_branch(
	root: TreeItem,
	grp: AddressableGroup,
	g_idx: int,
	resolved_list: Array,
	stats: Vector2i,
	query: String,
	keep_sel: String
) -> void:
	var g_item: TreeItem = _tree.create_item(root)
	var collapse_id: String = "group:" + grp.group_id
	var group_res_path: String = AddressableEnums.DEFAULT_GROUPS_DIR.path_join(grp.group_id + ".tres")
	var muted: Color = AddressableEditorTheme.color_muted()
	var loc_tag: String = (
		AddressableEditorI18n.t(&"tag.local")
		if grp.ship_in_base
		else AddressableEditorI18n.t(&"tag.remote")
	)
	var perm_tag: String = (
		AddressableEditorI18n.t(&"tag.scripts")
		if grp.allows_scripts()
		else AddressableEditorI18n.t(&"tag.assets")
	)
	var quadrant_text: String = "%s · %s" % [loc_tag, perm_tag]
	var labels_str: String = ", ".join(grp.default_labels)

	g_item.set_text(0, grp.group_id)
	g_item.set_tooltip_text(0, grp.group_id)
	g_item.set_icon(0, AddressableEditorTheme.icon(&"PackedDataContainer"))
	g_item.set_custom_color(0, AddressableEditorTheme.color_strong())
	g_item.set_text(1, quadrant_text)
	g_item.set_text_overrun_behavior(1, TextServer.OVERRUN_TRIM_ELLIPSIS)
	g_item.set_custom_color(1, AddressableEditorTheme.color_accent() if grp.ship_in_base else muted)
	var pol_tip: String = quadrant_text
	if not grp.dependencies.is_empty():
		pol_tip += "\n" + AddressableEditorI18n.t(&"tag.deps_fmt", [", ".join(grp.dependencies)])
	g_item.set_tooltip_text(1, pol_tip)

	g_item.set_text(2, group_res_path)
	g_item.set_text_overrun_behavior(2, TextServer.OVERRUN_TRIM_ELLIPSIS)
	g_item.set_tooltip_text(2, group_res_path)
	g_item.set_custom_color(2, muted)

	g_item.set_text(3, labels_str)
	g_item.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
	if not labels_str.is_empty():
		g_item.set_tooltip_text(3, labels_str)
	g_item.set_custom_color(3, muted)

	g_item.set_text(4, AddressableEditorI18n.t(&"fmt.file_count", [stats.x, AddressableEditorTheme.format_bytes(stats.y)]))
	g_item.set_text_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
	g_item.set_custom_color(4, muted)

	g_item.add_button(5, AddressableEditorTheme.icon(&"Folder"), _BTN_ADD_DIR, false, AddressableEditorI18n.t(&"menu.add_dir"))
	g_item.add_button(5, AddressableEditorTheme.icon(&"File"), _BTN_ADD_FILE, false, AddressableEditorI18n.t(&"menu.add_file"))
	g_item.add_button(5, AddressableEditorTheme.icon(&"Remove"), _BTN_REMOVE, false, AddressableEditorI18n.t(&"menu.delete_group"))

	for col: int in range(6):
		g_item.set_custom_bg_color(col, Color(1.0, 1.0, 1.0, 0.032))

	g_item.set_metadata(0, {
		"kind": "group",
		"group_idx": g_idx,
		"group_id": grp.group_id,
		"path": group_res_path,
		"collapse_id": collapse_id,
	})
	if keep_sel == collapse_id:
		g_item.select(0)

	var matched_children: int = 0
	for e_idx: int in range(grp.entries.size()):
		var entry: AddressableEntry = grp.entries[e_idx]
		if entry != null and _build_entry_branch(g_item, grp, g_idx, entry, e_idx, resolved_list, query, keep_sel):
			matched_children += 1

	if not query.is_empty():
		if matched_children == 0 and not (query in grp.group_id.to_lower()):
			root.remove_child(g_item)
			g_item.free()
			return
		g_item.collapsed = false
	else:
		g_item.collapsed = bool(_collapsed_keys.get(collapse_id, false))


func _build_entry_branch(
	g_item: TreeItem,
	grp: AddressableGroup,
	g_idx: int,
	entry: AddressableEntry,
	e_idx: int,
	resolved_list: Array,
	query: String,
	keep_sel: String
) -> bool:
	var eff_path: String = entry.resolve_effective_path()
	var sel_id: String = "entry:%s:%d" % [grp.group_id, e_idx]
	var muted: Color = AddressableEditorTheme.color_muted()
	var entry_labels_str: String = ", ".join(entry.labels)
	if not entry.is_folder:
		if not query.is_empty() and not _matches_query(query, entry.address_key, eff_path, entry.labels):
			return false
		var row: TreeItem = _tree.create_item(g_item)
		var fbytes: int = AddressableEditorTheme.get_file_bytes(eff_path)
		row.set_text(0, entry.address_key)
		row.set_text_overrun_behavior(0, TextServer.OVERRUN_TRIM_ELLIPSIS)
		row.set_tooltip_text(0, entry.address_key)
		row.set_icon(0, AddressableEditorTheme.file_icon(eff_path))
		row.set_text(2, eff_path)
		row.set_text_overrun_behavior(2, TextServer.OVERRUN_TRIM_ELLIPSIS)
		row.set_tooltip_text(2, eff_path)
		row.set_custom_color(2, muted)
		row.set_text(3, entry_labels_str)
		row.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
		if not entry_labels_str.is_empty():
			row.set_tooltip_text(3, entry_labels_str)
		row.set_custom_color(3, muted)
		row.set_text(4, AddressableEditorTheme.format_bytes(fbytes))
		row.set_text_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
		row.set_custom_color(4, muted)
		row.add_button(5, AddressableEditorTheme.icon(&"ShowInFileSystem"), _BTN_LOCATE, false, AddressableEditorI18n.t(&"menu.locate"))
		row.add_button(5, AddressableEditorTheme.icon(&"Close"), _BTN_REMOVE, false, AddressableEditorI18n.t(&"menu.remove_entry"))
		row.set_metadata(0, {
			"kind": "entry",
			"group_idx": g_idx,
			"group_id": grp.group_id,
			"entry_idx": e_idx,
			"is_folder": false,
			"is_script": eff_path.get_extension().to_lower() in ["gd", "gdc"],
			"key": entry.address_key,
			"path": eff_path,
			"uid": entry.asset_uid,
			"labels": entry_labels_str,
			"extensions": "",
			"collapse_id": sel_id,
		})
		if keep_sel == sel_id:
			row.select(0)
		return true

	var sub_files: Array[Dictionary] = _filter_folder_resolved(eff_path, resolved_list, query)
	if not query.is_empty() and sub_files.is_empty() and not _matches_query(query, entry.address_key, eff_path, entry.labels):
		return false

	var f_row: TreeItem = _tree.create_item(g_item)
	var folder_bytes: int = 0
	for sf: Dictionary in sub_files:
		folder_bytes += int(sf.get("bytes", 0))
	f_row.set_text(0, entry.address_key + "/")
	f_row.set_tooltip_text(0, entry.address_key + "/")
	f_row.set_icon(0, AddressableEditorTheme.icon(&"Folder"))
	f_row.set_icon_modulate(0, AddressableEditorTheme.color_folder())
	f_row.set_text(2, eff_path)
	f_row.set_text_overrun_behavior(2, TextServer.OVERRUN_TRIM_ELLIPSIS)
	f_row.set_tooltip_text(2, eff_path)
	f_row.set_custom_color(2, muted)
	f_row.set_text(3, entry_labels_str)
	f_row.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
	if not entry_labels_str.is_empty():
		f_row.set_tooltip_text(3, entry_labels_str)
	f_row.set_custom_color(3, muted)
	f_row.set_text(4, AddressableEditorI18n.t(&"fmt.file_count", [sub_files.size(), AddressableEditorTheme.format_bytes(folder_bytes)]))
	f_row.set_text_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
	f_row.set_custom_color(4, muted)
	f_row.add_button(5, AddressableEditorTheme.icon(&"ShowInFileSystem"), _BTN_LOCATE, false, AddressableEditorI18n.t(&"menu.locate"))
	f_row.add_button(5, AddressableEditorTheme.icon(&"Close"), _BTN_REMOVE, false, AddressableEditorI18n.t(&"menu.remove_entry"))
	f_row.set_metadata(0, {
		"kind": "entry",
		"group_idx": g_idx,
		"group_id": grp.group_id,
		"entry_idx": e_idx,
		"is_folder": true,
		"is_script": false,
		"key": entry.address_key,
		"path": eff_path,
		"uid": "",
		"labels": entry_labels_str,
		"extensions": entry.include_extensions,
		"collapse_id": sel_id,
	})
	if keep_sel == sel_id:
		f_row.select(0)

	for sf: Dictionary in sub_files:
		var leaf: TreeItem = _tree.create_item(f_row)
		var spath: String = str(sf.get("path", ""))
		var skey: String = str(sf.get("key", ""))
		var slabels: String = str(sf.get("labels", ""))
		var is_err_row: bool = bool(sf.get("policy_error", false))
		var leaf_id: String = "file:" + skey
		leaf.set_text(0, skey)
		leaf.set_tooltip_text(0, skey)
		leaf.set_text_overrun_behavior(0, TextServer.OVERRUN_TRIM_ELLIPSIS)
		leaf.set_icon(0, AddressableEditorTheme.file_icon(spath))
		if is_err_row:
			leaf.set_custom_color(0, AddressableEditorTheme.color_err())
		leaf.set_text(2, spath.trim_prefix(eff_path))
		leaf.set_text_overrun_behavior(2, TextServer.OVERRUN_TRIM_ELLIPSIS)
		leaf.set_tooltip_text(2, spath)
		leaf.set_custom_color(2, AddressableEditorTheme.color_err() if is_err_row else muted)
		leaf.set_text(3, slabels)
		leaf.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
		if not slabels.is_empty():
			leaf.set_tooltip_text(3, slabels)
		leaf.set_custom_color(3, muted)
		leaf.set_text(4, AddressableEditorTheme.format_bytes(int(sf.get("bytes", 0))))
		leaf.set_text_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
		leaf.set_custom_color(4, muted)
		leaf.add_button(5, AddressableEditorTheme.icon(&"ShowInFileSystem"), _BTN_LOCATE, false, AddressableEditorI18n.t(&"menu.locate"))
		leaf.set_metadata(0, {
			"kind": "resolved_file",
			"group_idx": g_idx,
			"group_id": grp.group_id,
			"entry_idx": e_idx,
			"is_folder": false,
			"is_script": bool(sf.get("is_script", false)),
			"key": skey,
			"path": spath,
			"uid": str(sf.get("uid", "")),
			"labels": slabels,
			"extensions": "",
			"collapse_id": leaf_id,
		})
		if keep_sel == leaf_id:
			leaf.select(0)

	f_row.collapsed = false if not query.is_empty() else bool(_collapsed_keys.get(sel_id, true))
	return true
#endregion


#region Bucket & Search Helpers
static func _calc_bucket_stats(entries_in_group: Array) -> Vector2i:
	var bytes_sum: int = 0
	for raw: Variant in entries_in_group:
		bytes_sum += int((raw as Dictionary).get("bytes", 0))
	return Vector2i(entries_in_group.size(), bytes_sum)


static func _filter_folder_resolved(prefix: String, resolved_list: Array, query: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for raw: Variant in resolved_list:
		var rec: Dictionary = raw as Dictionary
		var p: String = str(rec.get("path", ""))
		if not p.begins_with(prefix):
			continue
		if not query.is_empty():
			var hay: String = (str(rec.get("key", "")) + " " + p + " " + str(rec.get("labels", ""))).to_lower()
			if not (query in hay):
				continue
		out.append(rec)
	return out


static func _matches_query(query: String, key_str: String, path_str: String, labels: PackedStringArray) -> bool:
	var hay: String = (key_str + " " + path_str + " " + " ".join(labels)).to_lower()
	return query in hay
#endregion


#region Interaction Callbacks
func _on_item_selected() -> void:
	if _tree == null:
		return
	var sel: TreeItem = _tree.get_selected()
	if sel != null and sel.get_metadata(0) is Dictionary:
		selection_changed.emit(sel.get_metadata(0) as Dictionary)


func _on_item_activated() -> void:
	if _tree == null:
		return
	var sel: TreeItem = _tree.get_selected()
	if sel == null or not (sel.get_metadata(0) is Dictionary):
		return
	var meta: Dictionary = sel.get_metadata(0) as Dictionary
	var kind: String = str(meta.get("kind", ""))
	var is_folder: bool = bool(meta.get("is_folder", false))
	# 分组行与目录条目行双击直接展开或折叠子项列表，单文件行双击定位至文件系统
	if kind == "group" or is_folder or sel.get_first_child() != null:
		sel.collapsed = not sel.collapsed
		_on_item_collapsed(sel)
		selection_changed.emit(meta)
		return
	var vpath: String = str(meta.get("path", ""))
	if not vpath.is_empty():
		locate_path_requested.emit(vpath)


func _on_item_collapsed(item: TreeItem) -> void:
	if item != null and item.get_metadata(0) is Dictionary:
		var meta: Dictionary = item.get_metadata(0) as Dictionary
		var cid: String = str(meta.get("collapse_id", ""))
		if not cid.is_empty():
			_collapsed_keys[cid] = item.collapsed


func _on_button_clicked(item: TreeItem, _column: int, id: int, _mouse_btn: int) -> void:
	if item == null or not (item.get_metadata(0) is Dictionary):
		return
	var meta: Dictionary = item.get_metadata(0) as Dictionary
	var g_idx: int = int(meta.get("group_idx", -1))
	var kind: String = str(meta.get("kind", ""))
	if id == _BTN_ADD_DIR:
		add_entry_requested.emit(g_idx, true)
	elif id == _BTN_ADD_FILE:
		add_entry_requested.emit(g_idx, false)
	elif id == _BTN_LOCATE:
		locate_path_requested.emit(str(meta.get("path", "")))
	elif id == _BTN_REMOVE:
		if kind == "group":
			delete_group_requested.emit(g_idx)
		elif kind == "entry":
			remove_entry_requested.emit(g_idx, int(meta.get("entry_idx", -1)))


func _on_item_mouse_selected(_mouse_pos: Vector2, mouse_button_index: int) -> void:
	if _tree == null:
		return
	var sel: TreeItem = _tree.get_selected()
	if sel == null or not (sel.get_metadata(0) is Dictionary):
		return
	if mouse_button_index == MOUSE_BUTTON_LEFT:
		selection_changed.emit(sel.get_metadata(0) as Dictionary)
		return
	if mouse_button_index != MOUSE_BUTTON_RIGHT:
		return
	_context_meta = sel.get_metadata(0) as Dictionary
	_ctx_menu.clear()
	var kind: String = str(_context_meta.get("kind", ""))
	var is_folder: bool = bool(_context_meta.get("is_folder", false))
	if kind == "group":
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"GuiTreeArrowDown"), AddressableEditorI18n.t(&"menu.toggle_fold"), _MENU_TOGGLE_FOLD)
		_ctx_menu.add_separator()
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"Folder"), AddressableEditorI18n.t(&"menu.add_dir"), _MENU_ADD_DIR)
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"File"), AddressableEditorI18n.t(&"menu.add_file"), _MENU_ADD_FILE)
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"ShowInFileSystem"), AddressableEditorI18n.t(&"menu.locate"), _MENU_LOCATE)
		_ctx_menu.add_separator()
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"Remove"), AddressableEditorI18n.t(&"menu.delete_group"), _MENU_REMOVE)
	else:
		if is_folder:
			_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"GuiTreeArrowDown"), AddressableEditorI18n.t(&"menu.toggle_fold"), _MENU_TOGGLE_FOLD)
			_ctx_menu.add_separator()
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"ActionCopy"), AddressableEditorI18n.t(&"menu.copy_key"), _MENU_COPY_KEY)
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"Script"), AddressableEditorI18n.t(&"menu.copy_code"), _MENU_COPY_CODE)
		_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"ShowInFileSystem"), AddressableEditorI18n.t(&"menu.locate"), _MENU_LOCATE)
		if kind == "entry":
			_ctx_menu.add_separator()
			_ctx_menu.add_icon_item(AddressableEditorTheme.icon(&"Close"), AddressableEditorI18n.t(&"menu.remove_entry"), _MENU_REMOVE)
	_ctx_menu.position = Vector2i(DisplayServer.mouse_get_position())
	_ctx_menu.popup()


func _on_ctx_menu_action(id: int) -> void:
	var g_idx: int = int(_context_meta.get("group_idx", -1))
	var kind: String = str(_context_meta.get("kind", ""))
	var key_str: String = str(_context_meta.get("key", ""))
	var path_str: String = str(_context_meta.get("path", ""))
	var is_folder: bool = bool(_context_meta.get("is_folder", false))
	match id:
		_MENU_TOGGLE_FOLD:
			if _tree != null and _tree.get_selected() != null:
				var sel: TreeItem = _tree.get_selected()
				sel.collapsed = not sel.collapsed
				_on_item_collapsed(sel)
		_MENU_ADD_DIR:
			add_entry_requested.emit(g_idx, true)
		_MENU_ADD_FILE:
			add_entry_requested.emit(g_idx, false)
		_MENU_COPY_KEY:
			DisplayServer.clipboard_set(key_str)
		_MENU_COPY_CODE:
			copy_snippet_requested.emit(
				key_str,
				path_str,
				is_folder,
				str(_context_meta.get("group_id", "")),
				bool(_context_meta.get("is_script", false))
			)
		_MENU_LOCATE:
			locate_path_requested.emit(path_str)
		_MENU_REMOVE:
			if kind == "group":
				delete_group_requested.emit(g_idx)
			elif kind == "entry":
				remove_entry_requested.emit(g_idx, int(_context_meta.get("entry_idx", -1)))


func _can_drop_data_fw(_at_pos: Vector2, data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	return str((data as Dictionary).get("type", "")) in ["files", "files_and_dirs"]


func _drop_data_fw(at_pos: Vector2, data: Variant) -> void:
	if _tree == null or not (data is Dictionary):
		return
	var raw_files: Variant = (data as Dictionary).get("files", PackedStringArray())
	if not (raw_files is PackedStringArray) or (raw_files as PackedStringArray).is_empty():
		return
	var target_item: TreeItem = _tree.get_item_at_position(at_pos)
	if target_item == null:
		target_item = _tree.get_selected()
	if target_item != null and target_item.get_metadata(0) is Dictionary:
		var meta: Dictionary = target_item.get_metadata(0) as Dictionary
		paths_dropped.emit(int(meta.get("group_idx", 0)), raw_files as PackedStringArray)
#endregion
