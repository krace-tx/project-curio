class_name RuntimeEnvironment
extends RefCounted

## 运行环境预设管理与宿主构建守卫服务。
##
## 定位：归属 framework/platform/env，负责加载环境预设注册表、按构建安全优先级选定生效 EnvPreset 并支持调试期快捷切换。
## 核心流程：采集宿主构建形态与调试环境覆写 -> 自动挂载 ProjectSettings 注册表资产或接收代码注册 -> 输出当前激活预设与生产安全信号。
## 依赖边界：仅依赖 EnvPreset、EnvRegistry 与 Result，零上层业务路径耦合。

## 当前激活的环境预设发生切换时触发。
signal preset_changed(preset: EnvPreset)

#region Module Dependency Manifest
## 框架运行时拓扑注册的模块唯一标识。
const MODULE_ID: StringName = &"env"
## 强依赖模块列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖模块列表。
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Public Constants
## ProjectSettings 中声明默认 EnvRegistry 资源路径的配置键。
const REGISTRY_SETTING_KEY: String = "application/env/registry_path"
## 注册表资源路径不存在或类型不匹配错误码。
const ERR_INVALID_REGISTRY: String = "Env.InvalidRegistry"
## 预设实例为空或缺少有效环境标识错误码。
const ERR_INVALID_PRESET: String = "Env.InvalidPreset"
## 目标环境标识未在当前注册表中登记错误码。
const ERR_PRESET_NOT_FOUND: String = "Env.PresetNotFound"
## 正式发布构建禁止运行期切换环境预设错误码。
const ERR_RELEASE_LOCKED: String = "Env.ReleaseLocked"
#endregion

#region Private Constants
## 非发布构建读取环境预设覆写标识的操作系统环境变量名。
const _ENV_VAR_KEY: String = "APP_ENV"
## 非发布构建读取环境预设覆写标识的命令行参数前缀。
const _CLI_ENV_PREFIX: String = "--env="
## 非发布构建读取环境预设覆写标识的命令行独立键名。
const _CLI_ENV_FLAG: String = "--env"
#endregion

#region State
## 当前绑定的环境预设注册表资源实例。
var _registry: EnvRegistry = null
## 当前激活生效的环境预设资源实例。
var _active_preset: EnvPreset = null
## 编辑器或调试态采集到的外部启动环境覆写标识。
var _debug_override_id: StringName = &""
## 当前是否为正式发布构建包。
var _is_release_build: bool = false
## 宿主操作系统平台标准名称。
var _platform_name: String = ""
#endregion


#region Lifecycle
## 采集宿主构建态并按项目配置自动挂载默认环境预设注册表。
func _init() -> void:
	_is_release_build = not OS.has_feature("editor") and not OS.is_debug_build()
	_platform_name = OS.get_name()
	if not _is_release_build:
		_debug_override_id = _detect_debug_override()
	var configured_path: String = str(ProjectSettings.get_setting(REGISTRY_SETTING_KEY, "")).strip_edges()
	if not configured_path.is_empty() and ResourceLoader.exists(configured_path):
		load_registry(configured_path)


## 框架统一生命周期初始化入口。
func initialize() -> Result:
	return Result.ok()


## 释放持有的预设与注册表资源引用。
func dispose() -> void:
	_active_preset = null
	_registry = null
#endregion


#region Preset Registration & Switching
## 从指定资源路径加载并绑定 EnvRegistry 预设切换表。
func load_registry(registry_path: String) -> Result:
	var path: String = registry_path.strip_edges()
	if path.is_empty() or not ResourceLoader.exists(path):
		return Result.err_code(ERR_INVALID_REGISTRY, "EnvRegistry resource not found: %s" % path)
	var loaded: EnvRegistry = ResourceLoader.load(path) as EnvRegistry
	if loaded == null:
		return Result.err_code(ERR_INVALID_REGISTRY, "Resource is not an EnvRegistry: %s" % path)
	return bind_registry(loaded)


## 绑定环境预设注册表实例并立即按当前构建态解析生效预设。
func bind_registry(registry: EnvRegistry) -> Result:
	if registry == null:
		return Result.err_code(ERR_INVALID_REGISTRY, "Cannot bind null EnvRegistry.")
	_registry = registry
	var resolved: EnvPreset = _registry.resolve_active_preset(_is_release_build, _debug_override_id)
	_apply_active_preset(resolved)
	return Result.ok(resolved)


## 代码动态注册单个环境预设，可选立即将其设为当前激活预设。
func register_preset(preset: EnvPreset, make_active: bool = false) -> Result:
	var id: StringName = EnvPreset.extract_id(preset)
	if preset == null or id.is_empty():
		return Result.err_code(ERR_INVALID_PRESET, "Cannot register null or unnamed EnvPreset.")
	if _registry == null:
		_registry = EnvRegistry.new()
	_registry.register(preset)
	if make_active or _active_preset == null:
		_apply_active_preset(preset)
	return Result.ok(preset)


## 按标识切换当前激活的环境预设，正式发布构建拒绝运行期动态切换。
func switch_preset(env_id: StringName) -> Result:
	if _is_release_build:
		return Result.err_code(ERR_RELEASE_LOCKED, "Switching environment preset at runtime is locked in release build.")
	if _registry == null:
		return Result.err_code(ERR_INVALID_REGISTRY, "No EnvRegistry bound.")
	var target: EnvPreset = _registry.find_preset(env_id)
	if target == null:
		return Result.err_code(ERR_PRESET_NOT_FOUND, "Environment preset not found: %s" % String(env_id))
	_registry.active_id = EnvPreset.extract_id(target)
	_apply_active_preset(target)
	return Result.ok(target)
#endregion


#region Preset & Host Queries
## 返回当前绑定的环境预设注册表，未绑定时返回 null。
func get_registry() -> EnvRegistry:
	return _registry


## 返回当前激活生效的环境预设资源，未绑定或未命中时返回 null。
func get_preset() -> EnvPreset:
	return _active_preset


## 返回当前生效环境预设的标准化标识，未配置注册表时按构建态回退默认标识。
func get_env_id() -> StringName:
	if _active_preset != null:
		var id: StringName = EnvPreset.extract_id(_active_preset)
		if not id.is_empty():
			return id
	return &"prod" if _is_release_build else &"local"


## 返回当前注册表中全部可用环境预设标识列表。
func list_env_ids() -> PackedStringArray:
	return _registry.list_ids() if _registry != null else PackedStringArray()


## 判断当前生效环境是否启用生产安全与日志门禁策略。
func is_prod() -> bool:
	if _active_preset != null:
		return EnvPreset.extract_is_production(_active_preset)
	return _is_release_build


## 判断当前是否为正式发布构建。
func is_release_build() -> bool:
	return _is_release_build


## 返回当前宿主操作系统标准名称。
func get_platform_name() -> String:
	return _platform_name


## 导出当前运行环境与预设状态只读诊断字典。
func get_diagnostics() -> Dictionary:
	return {
		"env_id": String(get_env_id()),
		"preset_path": _active_preset.resource_path if _active_preset != null else "",
		"registered_ids": list_env_ids(),
		"is_prod": is_prod(),
		"release_build": _is_release_build,
		"platform": _platform_name,
	}
#endregion


#region Internal Helpers
## 更新当前激活预设引用并在发生变更时派发信号。
func _apply_active_preset(next_preset: EnvPreset) -> void:
	if _active_preset == next_preset:
		return
	_active_preset = next_preset
	if _active_preset != null:
		preset_changed.emit(_active_preset)


## 按用户命令行参数优先、引擎命令行参数次之、操作系统环境变量兜底提取调试覆写标识。
static func _detect_debug_override() -> StringName:
	var user_id: StringName = _extract_cli_env(OS.get_cmdline_user_args())
	if not user_id.is_empty():
		return user_id
	var cmd_id: StringName = _extract_cli_env(OS.get_cmdline_args())
	if not cmd_id.is_empty():
		return cmd_id
	var os_val: String = OS.get_environment(_ENV_VAR_KEY).strip_edges().to_lower()
	return StringName(os_val) if not os_val.is_empty() else &""


## 从单段命令行参数切片中提取 --env 值。
static func _extract_cli_env(args: PackedStringArray) -> StringName:
	var count: int = args.size()
	for idx: int in range(count):
		var token: String = args[idx].strip_edges()
		if token.begins_with(_CLI_ENV_PREFIX):
			var inline_val: String = token.substr(_CLI_ENV_PREFIX.length()).strip_edges().to_lower()
			if not inline_val.is_empty():
				return StringName(inline_val)
		elif token == _CLI_ENV_FLAG and idx + 1 < count:
			var next_val: String = args[idx + 1].strip_edges().to_lower()
			if not next_val.is_empty() and not next_val.begins_with("-"):
				return StringName(next_val)
	return &""
#endregion
