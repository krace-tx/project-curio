@tool
class_name AddressableEntry
extends Resource

## 寻址分组内的单条资产或目录收纳规则资源。
##
## 定位：绑定逻辑寻址键、引擎原生资源 UID、目标路径、目录通配开关与多维业务标签。
## 核心流程：编辑器拖拽文件或目录生成本条目 -> 目录编译器展开匹配文件并绑定 UID 与逻辑键。
## 依赖边界：归属 addons/addressables/schema，纯序列化数据资源，零运行时外部依赖。

#region Exports
## 业务代码调用的逻辑寻址主键，目录模式下作为子文件键名前缀。
@export var address_key: String = ""

## 目标单文件或目录的虚拟路径。
@export var target_path: String = ""

## 单文件条目绑定的引擎原生 UID 文本，移动文件后用于自动修复目标路径。
@export var asset_uid: String = ""

## 当前条目是否代表递归收纳整个目录。
@export var is_folder: bool = false

## 目录模式下匹配的扩展名逗号分隔过滤串，留空匹配全部导出资源。
@export var include_extensions: String = ""

## 绑定至本条目的多维业务标签集合，供按标签批量预下或预加载。
@export var labels: PackedStringArray = PackedStringArray()
#endregion


#region Resolution Helpers
## 解析当前单文件条目的最新有效路径，若原路径失效则通过 UID 回查真实位置。
func resolve_effective_path() -> String:
	if is_folder:
		return _normalize_folder_path(target_path)
	if not target_path.is_empty() and ResourceLoader.exists(target_path):
		return target_path
	if asset_uid.begins_with("uid://"):
		var uid_id: int = ResourceUID.text_to_id(asset_uid)
		if uid_id != ResourceUID.INVALID_ID and ResourceUID.has_id(uid_id):
			var recovered: String = ResourceUID.get_id_path(uid_id)
			if not recovered.is_empty():
				return recovered
	return target_path


## 刷新并同步单文件条目的引擎原生 UID 字符串。
func sync_uid_from_path() -> void:
	if is_folder or target_path.is_empty():
		asset_uid = ""
		return
	var uid_id: int = ResourceLoader.get_resource_uid(target_path)
	if uid_id != ResourceUID.INVALID_ID:
		asset_uid = ResourceUID.id_to_text(uid_id)


## 解析逗号分隔的扩展名过滤集合并统一转换为小写点前缀或感叹号排除点前缀格式。
func parse_extension_filters() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var cleaned: String = include_extensions.strip_edges()
	if cleaned.is_empty():
		return out
	for part: String in cleaned.split(",", false):
		var token: String = part.strip_edges().to_lower()
		if token.is_empty():
			continue
		var is_neg: bool = token.begins_with("!")
		if is_neg:
			token = token.substr(1).strip_edges()
		if token.is_empty():
			continue
		if not token.begins_with("."):
			token = "." + token
		if is_neg:
			token = "!" + token
		if not out.has(token):
			out.append(token)
	return out


## 规范化目录虚拟路径确保以斜杠结尾。
static func _normalize_folder_path(raw_path: String) -> String:
	var clean: String = raw_path.strip_edges()
	if clean.is_empty():
		return ""
	return clean if clean.ends_with("/") else clean + "/"
#endregion
