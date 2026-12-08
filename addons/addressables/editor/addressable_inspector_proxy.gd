@tool
class_name AddressableInspectorProxy
extends Resource

## 桥接 Addressables 主屏选中项至 Godot 右侧原生 Inspector 面板的代理对象。
##
## 定位：承载当前选中的分组或资源上下文，使右侧原生 Inspector 面板直接渲染专属属性表单。
## 核心流程：主工作区更新选中状态 -> EditorInterface.inspect_object 挂载代理 -> 双向转发属性编辑信号。
## 依赖边界：归属 addons/addressables/editor，纯编辑器内存态检视器上下文对象。

#region Signals
## 分组四象限策略或依赖勾选在右侧 Inspector 被修改时发射。
signal group_settings_edited(group_idx: int, is_local: bool, allow_scripts: bool, restart_req: bool, default_labels: String, deps: PackedStringArray)
## 资源或目录条目的寻址地址、标签与后缀过滤在右侧 Inspector 被修改时发射。
signal asset_entry_edited(group_idx: int, entry_idx: int, new_key: String, new_labels: String, new_exts: String)
## 右侧 Inspector 点击定位按钮时发射。
signal locate_requested(vpath: String)
#endregion


#region Public State
## 当前渲染态：empty、group 或 asset。
var mode: String = "empty"
## 当前选中的分组索引。
var group_idx: int = -1
## 当前选中的分组实例。
var group_ref: AddressableGroup = null
## 全部分组快照，供依赖勾选列表渲染。
var all_groups: Array[AddressableGroup] = []
## 当前选中的资源或目录条目元数据。
var asset_meta: Dictionary = {}
## 当前挂载在右侧 Inspector 内的属性控件实例。
var active_drawer: AddressableDetailDrawer = null
#endregion


#region Engine Inspector Hooks
func _hide_script_from_inspector() -> bool:
	return true


func _hide_metadata_from_inspector() -> bool:
	return true
#endregion


#region Drawer Binding & State Sync
## 绑定由 EditorInspectorPlugin 创建的属性面板实例并注入当前状态。
func bind_drawer(drawer: AddressableDetailDrawer) -> void:
	active_drawer = drawer
	if drawer == null:
		return
	drawer.group_settings_edited.connect(
		func(g_idx: int, is_local: bool, allow_code: bool, restart_req: bool, def_labels: String, deps: PackedStringArray) -> void:
			group_settings_edited.emit(g_idx, is_local, allow_code, restart_req, def_labels, deps)
	)
	drawer.asset_entry_edited.connect(
		func(g_idx: int, e_idx: int, new_key: String, new_labels: String, new_exts: String) -> void:
			asset_entry_edited.emit(g_idx, e_idx, new_key, new_labels, new_exts)
	)
	drawer.locate_requested.connect(func(vpath: String) -> void: locate_requested.emit(vpath))
	if drawer.is_node_ready():
		sync_drawer()
	else:
		drawer.ready.connect(sync_drawer, CONNECT_ONE_SHOT)


## 切换为空状态并同步右侧 Inspector。
func set_empty_state() -> void:
	mode = "empty"
	group_idx = -1
	group_ref = null
	asset_meta.clear()
	resource_name = "Addressables"
	sync_drawer()


## 切换为分组编辑态并同步右侧 Inspector。
func set_group_state(g_idx: int, grp: AddressableGroup, groups: Array[AddressableGroup]) -> void:
	mode = "group"
	group_idx = g_idx
	group_ref = grp
	all_groups = groups
	asset_meta.clear()
	resource_name = grp.group_id if grp != null else "Addressables"
	sync_drawer()


## 切换为资源或目录条目编辑态并同步右侧 Inspector。
func set_asset_state(meta: Dictionary) -> void:
	mode = "asset"
	group_idx = int(meta.get("group_idx", -1))
	group_ref = null
	asset_meta = meta.duplicate()
	var key_str: String = str(meta.get("key", ""))
	resource_name = key_str if not key_str.is_empty() else "Addressables"
	sync_drawer()


## 判断当前右侧检视器内挂载的属性表单是否仍存活于场景树中。
func has_live_drawer() -> bool:
	return is_instance_valid(active_drawer) and active_drawer.is_inside_tree()


## 将当前代理状态实时推送至已挂载的右侧属性控件。
func sync_drawer() -> void:
	if not has_live_drawer() or not active_drawer.is_node_ready():
		return
	if mode == "group" and group_ref != null:
		active_drawer.show_group(group_idx, group_ref, all_groups)
	elif mode == "asset" and not asset_meta.is_empty():
		active_drawer.show_asset(asset_meta)
	else:
		active_drawer.show_empty()


## 刷新右侧已挂载属性面板的界面语言。
func refresh_locale() -> void:
	if is_instance_valid(active_drawer) and active_drawer.is_node_ready():
		active_drawer.refresh_locale()
#endregion
