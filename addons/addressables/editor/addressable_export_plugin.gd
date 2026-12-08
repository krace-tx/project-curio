@tool
class_name AddressableExportPlugin
extends EditorExportPlugin

## 寻址分包导出前检与目录刷新插件钩子。
##
## 定位：在 Godot 触发任意平台导出启动阶段自动执行依赖审计与寻址目录编译。
## 核心流程：_export_begin 调用 AddressableAnalyzer.analyze_project -> 刷新 runtime_catalog.json 与 slice_plan.json。
## 依赖边界：归属 addons/addressables/editor，仅在编辑器导出期介入。

#region Lifecycle Hooks
func _get_name() -> String:
	return "AddressablesCatalogExporter"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform != null


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	var report: Dictionary = AddressableAnalyzer.analyze_project()
	if not bool(report.get("ok", false)):
		push_error("[Addressables] Export dependency check failed with %d error(s)." % int(report.get("error_count", 0)))
		for raw_issue: Variant in report.get("issues", []):
			var item: Dictionary = raw_issue as Dictionary
			if str(item.get("severity", "")) == AddressableAnalyzer.SEVERITY_ERROR:
				push_error("[Addressables] " + str(item.get("message", "")))
#endregion
