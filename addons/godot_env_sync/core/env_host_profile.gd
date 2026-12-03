@tool
class_name EnvHostProfile
extends RefCounted

## 宿主操作系统能力矩阵与跨平台路径工具

enum HostOS {
	MACOS,
	WINDOWS,
	LINUX,
}


static func current_os() -> HostOS:
	var name: String = OS.get_name()
	if name == "macOS":
		return HostOS.MACOS
	if name == "Windows":
		return HostOS.WINDOWS
	return HostOS.LINUX


static func is_macos() -> bool:
	return current_os() == HostOS.MACOS


static func is_windows() -> bool:
	return current_os() == HostOS.WINDOWS


static func is_linux() -> bool:
	return current_os() == HostOS.LINUX


static func home_dir() -> String:
	if is_windows():
		var profile: String = OS.get_environment("USERPROFILE").strip_edges()
		if not profile.is_empty():
			return profile.replace("\\", "/")
		var combined: String = OS.get_environment("HOMEDRIVE") + OS.get_environment("HOMEPATH")
		return combined.replace("\\", "/")
	return OS.get_environment("HOME").strip_edges()


static func default_toolchain_root() -> String:
	var env_root: String = OS.get_environment("GODOT_TOOLCHAIN_HOME").strip_edges()
	if not env_root.is_empty():
		return env_root.replace("\\", "/")
	return home_dir().path_join("Tools/godot-tools")


static func exe_name(base: String) -> String:
	return base + ".exe" if is_windows() else base


static func bat_name(base: String) -> String:
	return base + ".bat" if is_windows() else base


static func supports_apple_sdk() -> bool:
	return is_macos()


static func needs_vulkan_sdk() -> bool:
	return is_macos()


static func supports_windows_native() -> bool:
	return is_windows()


static func supports_mingw_cross() -> bool:
	return not is_windows()


static func shield_target_platforms() -> Array[StringName]:
	if is_macos():
		return [&"macos", &"ios", &"android", &"windows", &"web"]
	if is_windows():
		return [&"windows", &"android", &"web"]
	return [&"linuxbsd", &"windows", &"android", &"web"]


static func which(bin_name: String) -> String:
	if is_windows():
		var out_win: String = exec_stdout("where.exe", PackedStringArray([bin_name]))
		if not out_win.is_empty():
			return out_win.get_slice("\n", 0).strip_edges().replace("\\", "/")
		return ""
	for d: String in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]:
		var candidate: String = d.path_join(bin_name)
		if FileAccess.file_exists(candidate):
			return candidate
	return exec_stdout("which", PackedStringArray([bin_name]))


static func exec_stdout(exe: String, args: PackedStringArray) -> String:
	var out: Array = []
	var code: int = OS.execute(exe, args, out, true)
	return str(out[0]).strip_edges() if code == 0 and not out.is_empty() else ""


static func latest_subdir(base_dir: String) -> String:
	if base_dir.is_empty() or not DirAccess.dir_exists_absolute(base_dir):
		return ""
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return ""
	var entries: Array[String] = []
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while not name.is_empty():
		if dir.current_is_dir() and not name.begins_with("."):
			entries.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	if entries.is_empty():
		return ""
	entries.sort()
	return base_dir.path_join(entries[entries.size() - 1])
