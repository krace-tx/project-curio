@tool
class_name EnvPreset
extends Resource

## 环境预设资源基类。
##
## 定位：归属 framework/platform/env/types，定义单个部署或调试环境预设的基础标识与生产安全属性。
## 核心流程：项目层直接实例化或继承扩展专属端点与策略字段，保存为独立 tres 资产后注册至 EnvRegistry 统一管理。
## 依赖边界：零外部服务依赖，不持有 EnvRegistry 反向引用以避免引用计数环。

#region Exports
@export_group("Environment Identity")
## 环境预设唯一标识，留空时自动按资源文件名推导。
@export var env_id: StringName = &"local"

## 是否启用生产级安全防线与默认告警日志阈值。
@export var is_production: bool = false
#endregion


#region Public API
## 解析当前预设的标准化小写标识，未显式配置时从资源路径文件名推导。
func resolve_id() -> StringName:
	return EnvPreset.extract_id(self)


## 从任意预设资源实例安全提取标准化环境标识，兼容编辑器占位脚本实例。
static func extract_id(preset: Resource) -> StringName:
	if preset == null:
		return &""
	var raw_val: Variant = preset.get(&"env_id")
	var cleaned: String = String(raw_val).strip_edges().to_lower() if raw_val != null else ""
	if not cleaned.is_empty():
		return StringName(cleaned)
	if not preset.resource_path.is_empty():
		var stem: String = preset.resource_path.get_file().get_basename().to_lower()
		stem = stem.trim_prefix("env_").strip_edges()
		if not stem.is_empty():
			return StringName(stem)
	return &""


## 从任意预设资源实例安全读取生产环境布尔标记，兼容编辑器占位脚本实例。
static func extract_is_production(preset: Resource) -> bool:
	if preset == null:
		return false
	return bool(preset.get(&"is_production"))
#endregion
