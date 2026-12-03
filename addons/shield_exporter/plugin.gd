@tool
extends EditorPlugin

## ShieldExporter 编辑器插件入口，仅负责向 Godot 导出管线装配、注册与卸载 ShieldExportPlugin。
## 本脚本仅在编辑器生效，正式打包时由 .exportignore 剥离，不随游戏运行包分发。


#region 导出插件句柄

## 持有当前已注册的导出拦截器实例，用于插件停用或重载时配对注销。
var _export_plugin: ShieldExportPlugin = null

## 持有当前已注册的导出检查器悬浮说明插件实例。
var _inspector_plugin: ShieldExportInspectorPlugin = null

#endregion


#region EditorPlugin 生命周期

## 编辑器启用插件时装配并挂载导出拦截器与检查器悬浮说明插件。
func _enter_tree() -> void:
	_export_plugin = ShieldExportPlugin.new()
	add_export_plugin(_export_plugin)
	_inspector_plugin = ShieldExportInspectorPlugin.new()
	add_inspector_plugin(_inspector_plugin)


## 编辑器禁用或卸载插件时移除导出拦截器与检查器插件并释放引用。
func _exit_tree() -> void:
	if _inspector_plugin != null:
		remove_inspector_plugin(_inspector_plugin)
		_inspector_plugin = null
	if _export_plugin != null:
		remove_export_plugin(_export_plugin)
		_export_plugin = null

#endregion
