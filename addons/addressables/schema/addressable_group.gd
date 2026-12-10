@tool
class_name AddressableGroup
extends Resource

## 独立寻址分包组配置资源，对标 Unity AddressableAssetGroup。
##
## 定位：集中声明单个逻辑分包的构建阶段、底包内置策略、代码准入权限、上游依赖与条目集合。
## 核心流程：存放于 res://addressables/groups/ -> 经编译器产出运行时目录与加密切片计划。
## 依赖边界：归属 addons/addressables/schema，仅组合 AddressableEnums 与 AddressableEntry。

#region Exports
## 分包全局唯一蛇形命名标识，不可使用保留名 base。
@export var group_id: String = ""

## 分包交付与挂载阶段。
@export var stage: AddressableEnums.BuildStage = AddressableEnums.BuildStage.ON_DEMAND

## 是否随客户端首包直接打入 base.spck。
@export var ship_in_base: bool = false

## 热更该分包时是否必须延迟至下次冷启动预挂载生效。
@export var restart_required: bool = false

## 分包内容权限策略，纯资源组允许运行期从 VFS 热解挂并删包回收空间。
@export var content_policy: AddressableEnums.ContentPolicy = AddressableEnums.ContentPolicy.ASSETS_ONLY

## 显式声明的上游依赖分包 ID 列表，挂载本包前按拓扑顺序先行就绪。
@export var dependencies: PackedStringArray = PackedStringArray()

## 组内默认继承的公共标签列表。
@export var default_labels: PackedStringArray = PackedStringArray()

## 组内收纳的单文件或目录规则条目列表。
@export var entries: Array[AddressableEntry] = []
#endregion


#region Helpers
func _hide_script_from_inspector() -> bool:
	return true


func _hide_metadata_from_inspector() -> bool:
	return true


## 判断当前分组是否允许包含可执行脚本与场景内联脚本。
func allows_scripts() -> bool:
	return content_policy == AddressableEnums.ContentPolicy.ALLOW_SCRIPTS


## 判断当前分组更新是否要求重启进程生效。
func requires_restart_on_update() -> bool:
	return restart_required or stage == AddressableEnums.BuildStage.BOOT


## 按目标虚拟路径查找已存在的条目，未命中返回 null。
func find_entry_by_path(vpath: String) -> AddressableEntry:
	var norm_dir: String = vpath if vpath.ends_with("/") else vpath + "/"
	for item: AddressableEntry in entries:
		if item == null:
			continue
		if item.is_folder and item.resolve_effective_path() == norm_dir:
			return item
		if not item.is_folder and item.resolve_effective_path() == vpath:
			return item
	return null


## 向当前分组幂等添加目录或单文件条目并返回该条目实例。
func add_or_update_path(vpath: String, as_folder: bool, custom_key: String = "") -> AddressableEntry:
	var existing: AddressableEntry = find_entry_by_path(vpath)
	if existing != null:
		if not custom_key.is_empty():
			existing.address_key = custom_key
		return existing
	var entry: AddressableEntry = AddressableEntry.new()
	entry.is_folder = as_folder
	entry.target_path = (vpath if vpath.ends_with("/") else vpath + "/") if as_folder else vpath
	entry.address_key = custom_key if not custom_key.is_empty() else derive_default_key(vpath, as_folder)
	entry.sync_uid_from_path()
	entries.append(entry)
	return entry


## 根据虚拟路径自动派生简洁稳定的默认逻辑寻址键。
static func derive_default_key(vpath: String, as_folder: bool) -> String:
	var trimmed: String = vpath.trim_prefix("res://").trim_suffix("/")
	if trimmed.begins_with("src/test/"):
		var rest: String = trimmed.trim_prefix("src/test/")
		var slash_idx: int = rest.find("/")
		if slash_idx > 0:
			trimmed = rest.substr(slash_idx + 1)
	for prefix: String in ["src/game/", "src/features/", "src/assets/", "game/", "features/", "assets/", "src/"]:
		if trimmed.begins_with(prefix):
			trimmed = trimmed.trim_prefix(prefix)
			break
	if as_folder:
		return trimmed
	var ext: String = trimmed.get_extension()
	return trimmed.trim_suffix("." + ext) if not ext.is_empty() else trimmed
#endregion
