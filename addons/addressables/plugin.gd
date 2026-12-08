@tool
extends EditorPlugin

## 寻址分包编辑器主插件入口，挂载顶栏工作区、检视器弱引用选框、文件树右键入组菜单与导出门禁。
##
## 定位：统筹 addons/addressables 四大编辑器扩展组件的注册与卸载生命周期。
## 核心流程：_enter_tree 挂载主屏视图与三类插件扩展 -> _exit_tree 对称解绑并销毁视图。
## 依赖边界：归属 addons/addressables，导出发布时由 .exportignore 物理剥离。

#region Private State
var _workspace: AddressableWorkspaceView = null
var _ref_inspector: AddressableRefInspector = null
var _fs_menu: AddressableFsContextMenu = null
var _export_plugin: AddressableExportPlugin = null
#endregion


#region EditorPlugin Lifecycle
func _enter_tree() -> void:
	_workspace = _resolve_workspace()
	if _workspace != null:
		_workspace.visible = false

	_ref_inspector = AddressableRefInspector.new()
	_ref_inspector.external_group_mutated.connect(func() -> void:
		var ws: AddressableWorkspaceView = _resolve_workspace()
		if ws != null:
			ws.reload_workspace()
	)
	add_inspector_plugin(_ref_inspector)

	_fs_menu = AddressableFsContextMenu.new()
	_fs_menu.groups_mutated.connect(func() -> void:
		var ws: AddressableWorkspaceView = _resolve_workspace()
		if ws != null:
			ws.reload_workspace()
	)
	add_context_menu_plugin(EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM, _fs_menu)

	_export_plugin = AddressableExportPlugin.new()
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	if _export_plugin != null:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
	if _fs_menu != null:
		remove_context_menu_plugin(_fs_menu)
		_fs_menu = null
	if _ref_inspector != null:
		remove_inspector_plugin(_ref_inspector)
		_ref_inspector = null
	var ws: AddressableWorkspaceView = _resolve_workspace()
	if ws != null:
		ws.queue_free()
	_workspace = null


func _has_main_screen() -> bool:
	return true


func _get_plugin_name() -> String:
	return "Addressables"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon("PackedDataContainer", "EditorIcons")


func _make_visible(visible: bool) -> void:
	var ws: AddressableWorkspaceView = _resolve_workspace()
	if ws != null:
		ws.visible = visible
		if visible:
			ws.reload_workspace()
			ws.sync_inspector_on_open()


func _resolve_workspace() -> AddressableWorkspaceView:
	if is_instance_valid(_workspace) and _workspace.is_inside_tree():
		return _workspace
	if not Engine.is_editor_hint():
		return null
	var main_screen: Control = EditorInterface.get_editor_main_screen()
	if main_screen == null:
		return null
	for child: Node in main_screen.get_children():
		if child is AddressableWorkspaceView:
			_workspace = child as AddressableWorkspaceView
			return _workspace
	_workspace = AddressableWorkspaceView.new()
	_workspace.visible = false
	main_screen.add_child(_workspace)
	return _workspace
#endregion
