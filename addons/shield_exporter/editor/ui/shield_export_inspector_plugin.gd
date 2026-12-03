@tool
class_name ShieldExportInspectorPlugin
extends EditorInspectorPlugin

## 导出预设检查器插件，为全部 shield/* 导出选项注入自定义中文悬浮说明提示。

const _TARGET_OBJECT_CLASS: String = "EditorExportPreset"


func _can_handle(object: Object) -> bool:
	return object != null and object.get_class() == _TARGET_OBJECT_CLASS


func _parse_property(
	_object: Object,
	type: Variant.Type,
	name: String,
	_hint_type: PropertyHint,
	_hint_string: String,
	_usage_flags: int,
	_wide: bool
) -> bool:
	if not ShieldExportOptions.has_description(name):
		return false
	var prop: ShieldExportOptionProperty = ShieldExportOptionProperty.new(
		name,
		type,
		ShieldExportOptions.get_description(name)
	)
	add_property_editor(name, prop)
	return true
