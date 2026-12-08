@tool
class_name EnvRegistry
extends Resource

## 环境预设注册表与快捷切换资源。
##
## 定位：归属 framework/platform/env/types，集中登记多份 EnvPreset 资源并在编辑器检查器内提供下拉与拖拽快捷切换入口。
## 核心流程：登记预设资产列表 -> 检查器动态生成 active_id 与 release_id 枚举下拉框并同步 active_preset 快捷预览槽 -> 运行期按安全优先级解析生效预设。
## 依赖边界：仅单向持有 EnvPreset 资源数组，虚拟属性 active_preset 仅在编辑器渲染不重复落盘。

#region Exports
@export_group("Quick Switch")
## 编辑器与调试构建当前激活的环境预设标识。
@export var active_id: StringName = &"local":
	set(value):
		var norm: StringName = _normalize_id(value)
		if active_id == norm:
			return
		active_id = norm
		notify_property_list_changed()
		emit_changed()

## 正式发布构建强制锁定的环境预设标识，防止本地调试选项泄漏至线上包。
@export var release_id: StringName = &"prod":
	set(value):
		var norm: StringName = _normalize_id(value)
		if release_id == norm:
			return
		release_id = norm
		notify_property_list_changed()
		emit_changed()

@export_group("Registered Presets")
## 已注册的环境预设 tres 资源列表。
@export var presets: Array[EnvPreset] = []:
	set(value):
		presets = value
		_ensure_valid_selection()
		notify_property_list_changed()
		emit_changed()
#endregion


#region Public API
## 代码动态注册或同标识覆盖单个环境预设，传入空预设或无标识预设时返回 false。
func register(preset: EnvPreset) -> bool:
	var id: StringName = EnvPreset.extract_id(preset)
	if id.is_empty():
		return false
	for idx: int in range(presets.size()):
		if EnvPreset.extract_id(presets[idx]) == id:
			presets[idx] = preset
			notify_property_list_changed()
			emit_changed()
			return true
	presets.append(preset)
	_ensure_valid_selection()
	notify_property_list_changed()
	emit_changed()
	return true


## 判断指定标识的环境预设是否已注册。
func has_preset(id: StringName) -> bool:
	return find_preset(id) != null


## 按标识查找已注册的环境预设资源，未命中时返回 null。
func find_preset(id: StringName) -> EnvPreset:
	var target: StringName = _normalize_id(id)
	if target.is_empty():
		return null
	for preset: EnvPreset in presets:
		if EnvPreset.extract_id(preset) == target:
			return preset
	return null


## 按注册顺序返回全部去重后的有效预设标识列表。
func list_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for preset: EnvPreset in presets:
		var id: StringName = EnvPreset.extract_id(preset)
		if not id.is_empty() and not out.has(String(id)):
			out.append(String(id))
	return out


## 按构建态、导出特性标签与调试覆写标识解析最终生效的环境预设资源。
func resolve_active_preset(is_release_build: bool, debug_override_id: StringName = &"") -> EnvPreset:
	if not is_release_build and not debug_override_id.is_empty():
		var overridden: EnvPreset = find_preset(debug_override_id)
		if overridden != null:
			return overridden

	var feature_matched: EnvPreset = _find_feature_preset()
	if feature_matched != null:
		return feature_matched

	if is_release_build:
		var release_matched: EnvPreset = _resolve_release_preset()
		if release_matched != null:
			return release_matched

	var selected: EnvPreset = find_preset(active_id)
	return selected if selected != null else _first_non_null_preset()
#endregion


#region Editor Inspector Shortcut
## 动态将 active_id 与 release_id 渲染为已注册预设的检查器下拉列表。
func _validate_property(property: Dictionary) -> void:
	var prop_name: String = str(property.get("name", ""))
	if prop_name != "active_id" and prop_name != "release_id":
		return
	var ids: PackedStringArray = list_ids()
	if ids.is_empty():
		return
	property["hint"] = PROPERTY_HINT_ENUM
	property["hint_string"] = ",".join(ids)


## 向检查器注入非落盘虚拟快捷槽 active_preset，支持直接展开编辑或拖入 tres 一步切换。
func _get_property_list() -> Array[Dictionary]:
	return [
		{
			"name": "active_preset",
			"type": TYPE_OBJECT,
			"hint": PROPERTY_HINT_RESOURCE_TYPE,
			"hint_string": "EnvPreset",
			"usage": PROPERTY_USAGE_EDITOR,
		}
	]


## 读取虚拟快捷槽当前指向的环境预设资源。
func _get(property: StringName) -> Variant:
	if property == &"active_preset":
		return find_preset(active_id)
	return null


## 接收拖入虚拟快捷槽的预设资源，未注册时自动纳入列表并立即切换为激活态。
func _set(property: StringName, value: Variant) -> bool:
	if property != &"active_preset":
		return false
	var preset: EnvPreset = value as EnvPreset
	if preset == null:
		return true
	var id: StringName = EnvPreset.extract_id(preset)
	if id.is_empty():
		return true
	if find_preset(id) == null:
		presets.append(preset)
	active_id = id
	notify_property_list_changed()
	emit_changed()
	return true
#endregion


#region Internal Helpers
## 查找与当前引擎导出特性标签匹配的已注册环境预设。
func _find_feature_preset() -> EnvPreset:
	for preset: EnvPreset in presets:
		var id: StringName = EnvPreset.extract_id(preset)
		if not id.is_empty() and OS.has_feature(String(id)):
			return preset
	return null


## 解析正式发布构建锁定的生产预设，优先匹配 release_id 其次回退生产标记预设。
func _resolve_release_preset() -> EnvPreset:
	var rel_preset: EnvPreset = find_preset(release_id)
	if rel_preset != null:
		return rel_preset
	for preset: EnvPreset in presets:
		if preset != null and EnvPreset.extract_is_production(preset):
			return preset
	return null


## 返回注册列表中首个非空环境预设作为兜底回退项。
func _first_non_null_preset() -> EnvPreset:
	for preset: EnvPreset in presets:
		if preset != null:
			return preset
	return null


## 当激活标识为空或失效时自动对齐至首个有效注册预设。
func _ensure_valid_selection() -> void:
	if find_preset(active_id) != null:
		return
	var ids: PackedStringArray = list_ids()
	if not ids.is_empty():
		active_id = StringName(ids[0])


## 将环境标识统一清洗为去空白小写 StringName。
static func _normalize_id(raw_id: StringName) -> StringName:
	var cleaned: String = String(raw_id).strip_edges().to_lower()
	return StringName(cleaned) if not cleaned.is_empty() else &""
#endregion
