@tool
class_name AddressableFsContextMenu
extends EditorContextMenuPlugin

## 文件系统面板右键快捷加入寻址分包组菜单插件。
##
## 定位：在左侧文件系统树右键任意目录或资产时提供一键入组子菜单并自动刷新寻址目录。
## 核心流程：_popup_menu 读取全部分组构建 PopupMenu -> 点击后写入分组资源并触发编译与工作区刷新。
## 依赖边界：归属 addons/addressables/editor，仅在编辑器文件系统上下文激活。

#region Signals
## 条目通过右键菜单写入分组后发射通知主工作区刷新。
signal groups_mutated
#endregion


#region Private State
## 最近一次弹出右键菜单选中的路径快照。
var _pending_paths: PackedStringArray = PackedStringArray()
## 最近一次菜单关联的分组列表。
var _menu_groups: Array[AddressableGroup] = []
#endregion


#region Context Menu Hook
func _popup_menu(paths: PackedStringArray) -> void:
	if paths.is_empty():
		return
	_menu_groups = AddressableCatalogCompiler.load_all_groups()
	if _menu_groups.is_empty():
		return
	_pending_paths = paths.duplicate()
	var sub: PopupMenu = PopupMenu.new()
	for idx: int in range(_menu_groups.size()):
		sub.add_item(_menu_groups[idx].group_id, idx)
	sub.id_pressed.connect(_on_group_chosen)
	add_context_submenu_item(AddressableEditorI18n.t(&"menu.fs_submenu"), sub, AddressableEditorTheme.icon(&"PackedDataContainer"))


func _on_group_chosen(id: int) -> void:
	if id < 0 or id >= _menu_groups.size():
		return
	var grp: AddressableGroup = _menu_groups[id]
	for p: String in _pending_paths:
		if p.is_empty():
			continue
		var is_dir: bool = p.ends_with("/") or DirAccess.dir_exists_absolute(p)
		if AddressableCatalogCompiler.path_contains_scripts(p):
			grp.content_policy = AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		grp.add_or_update_path(p, is_dir)
	AddressableCatalogCompiler.save_group(grp)
	AddressableCatalogCompiler.compile_all()
	groups_mutated.emit()
#endregion
