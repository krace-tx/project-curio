@tool
class_name AddressableSettings
extends Resource

## 寻址分包插件项目级全局设置资源。
##
## 定位：保存编辑器三态运行模拟开关、虚拟延迟、代码生成开关与默认远端镜像配置。
## 核心流程：编辑器主工作区修改后持久化至 res://addressables/settings.tres。
## 依赖边界：归属 addons/addressables/schema，仅依赖 AddressableEnums。

#region Exports
## 当前生效的编辑器运行模拟模式，导出真机发布态自动强制锁定为 PACKED。
@export var play_mode: AddressableEnums.PlayMode = AddressableEnums.PlayMode.FAST

## VIRTUAL 模拟模式下首次挂载按需分包的人工网络延迟毫秒数。
@export_range(0, 5000, 10) var virtual_mount_delay_ms: int = 80

## VIRTUAL 模拟模式下严禁直接绕过寻址门面读取未挂载按需组资源。
@export var enforce_virtual_isolation: bool = true

## 编译目录时是否同步生成静态强类型常量脚本 AddressKeys。
@export var generate_keys_script: bool = true

## 自动生成的静态地址常量脚本虚拟路径。
@export var keys_script_path: String = AddressableEnums.DEFAULT_KEYS_SCRIPT_PATH

## 引用计数归零后纯缓存资源保留在待回收缓冲池的宽限秒数。
@export_range(0.0, 300.0, 1.0) var release_grace_seconds: float = 15.0

## 跨包共享隐式依赖一键抽离时使用的目标公共组标识。
@export var shared_group_id: String = "assets_shared"

## 可选默认远端 CDN 基础镜像地址。
@export var remote_cdn_url: String = ""
#endregion


#region Loader
## 加载项目寻址全局设置，磁盘不存在时返回带默认值的内存实例。
static func load_or_default(settings_path: String = AddressableEnums.DEFAULT_SETTINGS_PATH) -> AddressableSettings:
	if ResourceLoader.exists(settings_path):
		var loaded: AddressableSettings = ResourceLoader.load(settings_path) as AddressableSettings
		if loaded != null:
			return loaded
	return AddressableSettings.new()
#endregion
