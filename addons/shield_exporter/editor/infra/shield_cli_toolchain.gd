@tool
class_name ShieldCliToolchain
extends RefCounted

## shield-cli 本地构建工具链管理器，负责可执行路径解析、主密钥存在校验、C++ 源码时间戳检测与 CMake 增量重编。


#region 工程与源码路径常量

## 离线构建器 C++ 源码目录相对路径。
const CLI_SRC_REL: String = "addons/shield_exporter/native/shield-cli"

## 离线构建器 CMake 构建输出目录相对路径。
const CLI_BUILD_REL: String = "build/shield-cli"

## 引擎内置 C++ 安全核源码目录相对路径。
const MODULE_SRC_REL: String = "addons/shield_exporter/native/godot-module/shield"

## 多态生成头文件输出目录相对路径。
const GEN_DIR_REL: String = "addons/shield_exporter/native/godot-module/shield/generated"

## 反大模型语义投毒词库目录相对路径。
const LEXICON_DIR_REL: String = "addons/shield_exporter/native/profiles/poison_lexicons"

#endregion


#region 路径解析与密钥校验

## 返回工程根目录磁盘绝对路径。
func resolve_project_root() -> String:
	return ProjectSettings.globalize_path("res://")


## 解析当前宿主操作系统对应的 shield-cli 可执行文件磁盘路径。
func resolve_cli_binary_path() -> String:
	var root: String = resolve_project_root()
	var suffix: String = ".exe" if OS.get_name() == "Windows" else ""
	var primary: String = root.path_join(CLI_BUILD_REL).path_join("shield-cli" + suffix)
	if FileAccess.file_exists(primary):
		return primary
	var release_bin: String = root.path_join(CLI_BUILD_REL).path_join("Release").path_join("shield-cli" + suffix)
	if FileAccess.file_exists(release_bin):
		return release_bin
	return primary


## 强校验离线主密钥必须已存在，严禁缺密钥时静默新建导致与既有模板失配。
func require_key_exists(key_abs_path: String) -> ShieldStepResult:
	if FileAccess.file_exists(key_abs_path):
		return ShieldStepResult.success()
	return ShieldStepResult.failure("Master key missing: " + key_abs_path + ". Sync team key or run keygen --init explicitly.")

#endregion


#region 源码时间戳检测与增量重编

## 确保离线构建器已编译且与 C++ 源码时间戳对齐，缺失或过期时自动调用 CMake 增量重编。
func ensure_cli_compiled() -> ShieldStepResult:
	var root: String = resolve_project_root()
	var bin_path: String = resolve_cli_binary_path()
	if FileAccess.file_exists(bin_path) and not _is_cli_stale(bin_path, root):
		return ShieldStepResult.success()

	var src_dir: String = root.path_join(CLI_SRC_REL)
	var bld_dir: String = root.path_join(CLI_BUILD_REL)
	var out: Array = []

	var cfg_rc: int = OS.execute("cmake", PackedStringArray(["-S", src_dir, "-B", bld_dir]), out, true)
	if cfg_rc != 0:
		return ShieldStepResult.failure("CMake configure failed: " + "\n".join(PackedStringArray(out)), cfg_rc)

	out.clear()
	var bld_rc: int = OS.execute("cmake", PackedStringArray(["--build", bld_dir, "--config", "Release", "-j4"]), out, true)
	if bld_rc != 0:
		return ShieldStepResult.failure("CMake build failed: " + "\n".join(PackedStringArray(out)), bld_rc)

	bin_path = resolve_cli_binary_path()
	if not FileAccess.file_exists(bin_path):
		return ShieldStepResult.failure("CMake build succeeded but shield-cli binary is missing at: " + bin_path)
	return ShieldStepResult.success()


func _is_cli_stale(bin_path: String, root: String) -> bool:
	if not FileAccess.file_exists(bin_path):
		return true
	var bin_mtime: int = FileAccess.get_modified_time(bin_path)
	var cli_mtime: int = _max_source_mtime(root.path_join(CLI_SRC_REL), false)
	var mod_mtime: int = _max_source_mtime(root.path_join(MODULE_SRC_REL), true)
	return cli_mtime > bin_mtime or mod_mtime > bin_mtime


func _max_source_mtime(dir_abs: String, skip_generated: bool) -> int:
	if dir_abs.is_empty() or not DirAccess.dir_exists_absolute(dir_abs):
		return 0
	var dir: DirAccess = DirAccess.open(dir_abs)
	if dir == null:
		return 0
	var latest: int = 0
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with("."):
			var full: String = dir_abs.path_join(entry)
			if dir.current_is_dir():
				if not (skip_generated and entry == "generated") and entry != "__pycache__":
					var sub_ts: int = _max_source_mtime(full, false)
					if sub_ts > latest:
						latest = sub_ts
			else:
				var ext: String = entry.get_extension().to_lower()
				if ext in ["cpp", "cc", "c", "h", "hpp"] or entry == "CMakeLists.txt":
					var mtime: int = FileAccess.get_modified_time(full)
					if mtime > latest:
						latest = mtime
		entry = dir.get_next()
	dir.list_dir_end()
	return latest

#endregion
