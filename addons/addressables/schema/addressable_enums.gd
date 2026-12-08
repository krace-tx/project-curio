@tool
class_name AddressableEnums
extends RefCounted

## 寻址分包插件全局枚举与路径契约定义。
##
## 定位：统一维护开发期运行模拟模式、分包加载阶段与内容安全权限常量。
## 核心流程：供配置资源、编辑器面板、目录编译器与运行时门面共享强类型枚举值。
## 依赖边界：归属 addons/addressables/schema，零外部业务与框架依赖。

#region Enums
## 开发期与真机态分包加载模拟模式。
enum PlayMode {
	FAST = 0,
	VIRTUAL = 1,
	PACKED = 2,
}

## 分包组交付与挂载阶段。
enum BuildStage {
	BOOT = 0,
	ON_DEMAND = 1,
}

## 分包内容代码准入与运行期解挂权限等级。
enum ContentPolicy {
	ASSETS_ONLY = 0,
	ALLOW_SCRIPTS = 1,
}
#endregion


#region Default Paths
## 默认项目侧寻址配置根目录。
const DEFAULT_CONFIG_DIR: String = "res://addressables"

## 默认全局设置资源路径。
const DEFAULT_SETTINGS_PATH: String = "res://addressables/settings.tres"

## 默认分组资源存放子目录。
const DEFAULT_GROUPS_DIR: String = "res://addressables/groups"

## 编译产出的运行时寻址目录路径。
const RUNTIME_CATALOG_PATH: String = "res://addressables/runtime_catalog.json"

## 编译产出的构建切片计划路径。
const SLICE_PLAN_PATH: String = "res://addressables/slice_plan.json"

## 默认自动生成的静态地址常量脚本路径。
const DEFAULT_KEYS_SCRIPT_PATH: String = "res://addressables/address_keys.gd"

## ProjectSettings 中记录配置目录的键名。
const SETTING_CONFIG_DIR: String = "addressables/config_dir"
#endregion


#region Helpers
## 将构建阶段枚举转换为清单协议标准字符串。
static func stage_to_string(stage: BuildStage) -> String:
	return "boot" if stage == BuildStage.BOOT else "on_demand"


## 将清单协议阶段字符串解析为枚举值。
static func stage_from_string(raw: String) -> BuildStage:
	return BuildStage.BOOT if raw == "boot" else BuildStage.ON_DEMAND
#endregion
