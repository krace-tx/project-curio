class_name FrameworkBootStep
extends BaseBootStep

## 框架内核装配与编辑器态原生扩展完整性核验步骤。
##
## 定位：冷启动流水线首步，驱动 App.bootstrap 安装全部 17 个框架子系统并按需核验 C++ 原生扩展指纹。
## 核心流程：执行 App.bootstrap -> 按 BootConfig 开关在编辑器态按 manifest.sha256 逐项核验动态库摘要。
## 依赖边界：归属 src/game/bootstrap/steps，仅依赖 App、Result 与引擎 ClassDB、HashingContext。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"framework"
## 原生扩展未激活错误码。
const _ERR_EXT_NOT_LOADED: String = "Boot.NativeExtNotLoaded"
## 原生动态库摘要失配错误码。
const _ERR_EXT_INTEGRITY: String = "Boot.NativeExtIntegrityMismatch"
## 编辑器态动态库 SHA-256 清单路径。
const _MANIFEST_PATH: String = "res://addons/godot_cpp_ext/bin/manifest.sha256"
## 动态库二进制目录前缀。
const _BIN_ROOT: String = "res://addons/godot_cpp_ext/bin/"
#endregion


#region BaseBootStep Contract
## 返回框架装配步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 异步执行内核装配并在配置开启时执行原生扩展摘要校验。
func execute_async(ctx: BootContext) -> Result:
	var boot_res: Result = await App.bootstrap()
	if boot_res.is_err():
		return boot_res
	if ctx.boot_config != null and ctx.boot_config.verify_native_ext:
		return _verify_native_ext_integrity()
	return Result.ok()
#endregion


#region Internal Helpers
static func _verify_native_ext_integrity() -> Result:
	if not ClassDB.class_exists(&"GodotCppExt"):
		return Result.err_code(_ERR_EXT_NOT_LOADED, "GodotCppExt extension is not active.")
	if not OS.has_feature("editor") or not FileAccess.file_exists(_MANIFEST_PATH):
		return Result.ok(true)
	var lines: PackedStringArray = FileAccess.get_file_as_string(_MANIFEST_PATH).split("\n", false)
	for raw_line: String in lines:
		var parts: PackedStringArray = raw_line.strip_edges().split(" ", false)
		if parts.size() < 2:
			continue
		var lib_path: String = _BIN_ROOT + parts[1]
		if not FileAccess.file_exists(lib_path):
			return Result.err_code(_ERR_EXT_INTEGRITY, "Missing listed native binary: %s" % parts[1])
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(FileAccess.get_file_as_bytes(lib_path))
		if digest.finish().hex_encode().to_lower() != parts[0].to_lower():
			return Result.err_code(_ERR_EXT_INTEGRITY, "Native binary digest mismatch: %s" % parts[1])
	return Result.ok(true)
#endregion
