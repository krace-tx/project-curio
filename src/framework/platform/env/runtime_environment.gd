class_name RuntimeEnvironment
extends BaseRuntimeEnvironment

## 运行环境不可变只读快照实现。[br]
##
## 定位：在构造阶段一次性采集并冻结部署档位、构建形态、平台与启动参数事实，全程 O(1) 只读查询。[br]
## 核心流程：捕获构建与平台 -> 采集命令行参数 -> 按安全防降级优先级冻结 EnvType.Tier。[br]
## 依赖边界：归属 framework/platform/env/internal，零外部服务依赖。

#region Module Dependency Manifest
## 框架运行时拓扑注册的模块唯一标识
const MODULE_ID: StringName = &"env"
## 强依赖模块列表
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖模块列表
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Constants
## 操作系统环境变量名，仅在 Debug 或编辑器构建中生效
const _ENV_VAR_KEY: String = "APP_ENV"
## 环境覆写命令行参数键名
const _ARG_ENV_KEY: String = "env"
#endregion

#region Immutable Snapshot State
var _tier: EnvType.Tier = EnvType.Tier.LOCAL
var _is_editor: bool = false
var _is_debug_build: bool = false
var _is_release_build: bool = false
var _app_version: String = "0.0.0"
var _platform_name: String = ""
var _is_desktop: bool = false
var _is_mobile: bool = false
var _is_web: bool = false
var _args: Dictionary = {}
var _flags: Dictionary = {}
#endregion


#region Lifecycle
## 构造并冻结运行环境只读快照；可选覆盖参数仅供测试隔离注入。
func _init(
	override_tier: int = -1,
	override_platform: String = "",
	override_args: PackedStringArray = PackedStringArray(),
	override_debug_build: int = -1,
	override_editor: int = -1
) -> void:
	_capture_snapshot(override_tier, override_platform, override_args, override_debug_build, override_editor)


func initialize() -> Result:
	return Result.ok()


func dispose() -> void:
	pass
#endregion


#region Deployment Tier
func get_tier() -> EnvType.Tier:
	return _tier


func get_tier_name() -> String:
	return EnvType.to_name(_tier)


func is_local() -> bool:
	return _tier == EnvType.Tier.LOCAL


func is_prod() -> bool:
	return _tier == EnvType.Tier.PROD
#endregion


#region Host, Build & Version
func is_editor() -> bool:
	return _is_editor


func is_debug_build() -> bool:
	return _is_debug_build


func is_release_build() -> bool:
	return _is_release_build


func has_feature(tag: String) -> bool:
	if tag.is_empty():
		return false
	return OS.has_feature(tag)


func get_app_version() -> String:
	return _app_version
#endregion


#region Platform
func get_platform_name() -> String:
	return _platform_name


func is_desktop() -> bool:
	return _is_desktop


func is_mobile() -> bool:
	return _is_mobile


func is_web() -> bool:
	return _is_web
#endregion


#region Launch Arguments & Diagnostics
func get_arg(key: String, default_value: String = "") -> String:
	var norm: String = _normalize_key(key)
	if norm.is_empty() or not _args.has(norm):
		return default_value
	return str(_args[norm])


func has_flag(flag: String) -> bool:
	var norm: String = _normalize_key(flag)
	if norm.is_empty():
		return false
	return _flags.has(norm) or _args.has(norm)


func get_diagnostics() -> Dictionary:
	return {
		"tier": get_tier_name(),
		"editor": _is_editor,
		"debug_build": _is_debug_build,
		"release_build": _is_release_build,
		"app_version": _app_version,
		"platform": _platform_name,
		"desktop": _is_desktop,
		"mobile": _is_mobile,
		"web": _is_web,
	}


func _to_string() -> String:
	var mode: String = "Editor" if _is_editor else ("Debug" if _is_debug_build else "Release")
	return "%s (%s, %s, v%s)" % [get_tier_name(), _platform_name, mode, _app_version]
#endregion


#region Internal Snapshot Detection
func _capture_snapshot(
	override_tier: int,
	override_platform: String,
	override_args: PackedStringArray,
	override_debug_build: int,
	override_editor: int
) -> void:
	_is_editor = OS.has_feature("editor") if override_editor < 0 else (override_editor != 0)
	_is_debug_build = OS.is_debug_build() if override_debug_build < 0 else (override_debug_build != 0)
	_is_release_build = not _is_editor and not _is_debug_build

	var ver: String = str(ProjectSettings.get_setting("application/config/version", "0.0.0")).strip_edges()
	_app_version = ver if not ver.is_empty() else "0.0.0"

	_platform_name = override_platform.strip_edges() if not override_platform.strip_edges().is_empty() else OS.get_name()
	var is_android: bool = _platform_name == "Android"
	var is_ios: bool = _platform_name == "iOS"
	_is_web = (_platform_name == "Web") or OS.has_feature("web")
	_is_mobile = not _is_editor and (is_android or is_ios)
	_is_desktop = _platform_name in ["Windows", "macOS", "Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD"]

	_parse_launch_args(override_args)
	_tier = _detect_deployment_tier(override_tier)


func _detect_deployment_tier(override_tier: int) -> EnvType.Tier:
	if EnvType.is_valid(override_tier):
		return override_tier as EnvType.Tier

	# 正式发布包禁止外部命令行与环境变量降级覆盖
	if _is_debug_build or _is_editor:
		var arg_tier: int = EnvType.try_parse(get_arg(_ARG_ENV_KEY, ""))
		if EnvType.is_valid(arg_tier):
			return arg_tier as EnvType.Tier

		var os_env: String = OS.get_environment(_ENV_VAR_KEY).strip_edges()
		if not os_env.is_empty():
			var env_tier: int = EnvType.try_parse(os_env)
			if EnvType.is_valid(env_tier):
				return env_tier as EnvType.Tier

	if OS.has_feature("prod") or OS.has_feature("production"):
		return EnvType.Tier.PROD
	if OS.has_feature("staging"):
		return EnvType.Tier.STAGING
	if OS.has_feature("dev") or OS.has_feature("development"):
		return EnvType.Tier.DEV
	if OS.has_feature("local"):
		return EnvType.Tier.LOCAL

	return EnvType.Tier.PROD if _is_release_build else EnvType.Tier.LOCAL


func _parse_launch_args(override_args: PackedStringArray) -> void:
	_args.clear()
	_flags.clear()
	if not override_args.is_empty():
		_ingest_arg_slice(override_args)
		return
	# 先读取引擎参数再读取 -- 后的用户参数，保证用户参数优先覆盖
	_ingest_arg_slice(OS.get_cmdline_args())
	_ingest_arg_slice(OS.get_cmdline_user_args())


func _ingest_arg_slice(raw_args: PackedStringArray) -> void:
	var count: int = raw_args.size()
	var i: int = 0
	while i < count:
		var token: String = raw_args[i].strip_edges()
		if not token.begins_with("--") or token.length() <= 2:
			i += 1
			continue
		var eq_idx: int = token.find("=")
		if eq_idx > 2:
			var k: String = _normalize_key(token.substr(0, eq_idx))
			var v: String = token.substr(eq_idx + 1).strip_edges()
			if not k.is_empty():
				_args[k] = v
				_flags[k] = true
			i += 1
			continue
		var key: String = _normalize_key(token)
		if not key.is_empty():
			_flags[key] = true
			if i + 1 < count and not raw_args[i + 1].strip_edges().begins_with("-"):
				_args[key] = raw_args[i + 1].strip_edges()
				i += 2
				continue
		i += 1


static func _normalize_key(raw_key: String) -> String:
	return raw_key.strip_edges().trim_prefix("--").to_lower()
#endregion
