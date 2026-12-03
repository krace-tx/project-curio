@tool
class_name SteamCmdLocator
extends RefCounted

## SteamCMD 自动寻址与官方安装包拉取命令构建器

const URL_MACOS: String = "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_osx.tar.gz"
const URL_LINUX: String = "https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz"
const URL_WINDOWS: String = "https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip"


static func is_windows_host() -> bool:
	return OS.get_name() == "Windows"


static func is_macos_host() -> bool:
	return OS.get_name() == "macOS"


static func default_toolchain_steamcmd_dir() -> String:
	var env_root: String = OS.get_environment("GODOT_TOOLCHAIN_HOME").strip_edges()
	if not env_root.is_empty():
		return env_root.path_join("steamcmd")
	var home: String = OS.get_environment("USERPROFILE" if is_windows_host() else "HOME").strip_edges()
	if home.is_empty():
		return ProjectSettings.globalize_path("user://steamcmd")
	return home.path_join("Tools/godot-tools/steamcmd")


static func expected_binary_in_dir(dir_path: String) -> String:
	if is_windows_host():
		return dir_path.path_join("steamcmd.exe")
	return dir_path.path_join("steamcmd.sh")


static func locate(project_root: String, custom_override: String = "") -> String:
	var clean_custom: String = custom_override.strip_edges()
	if not clean_custom.is_empty():
		if FileAccess.file_exists(clean_custom):
			return clean_custom
		if DirAccess.dir_exists_absolute(clean_custom):
			var inside: String = expected_binary_in_dir(clean_custom)
			if FileAccess.file_exists(inside):
				return inside

	var candidates := PackedStringArray()
	if is_windows_host():
		candidates.append(project_root.path_join("addons/steam_publisher/steampipe/builder/steamcmd.exe"))
		candidates.append(default_toolchain_steamcmd_dir().path_join("steamcmd.exe"))
		candidates.append("C:/steamcmd/steamcmd.exe")
	elif is_macos_host():
		candidates.append(project_root.path_join("addons/steam_publisher/steampipe/builder_osx/steamcmd.sh"))
		candidates.append(default_toolchain_steamcmd_dir().path_join("steamcmd.sh"))
		candidates.append("/opt/homebrew/bin/steamcmd")
		candidates.append("/usr/local/bin/steamcmd")
	else:
		candidates.append(project_root.path_join("addons/steam_publisher/steampipe/builder_linux/steamcmd.sh"))
		candidates.append(default_toolchain_steamcmd_dir().path_join("steamcmd.sh"))
		candidates.append("/usr/games/steamcmd")
		candidates.append("/usr/bin/steamcmd")

	for cand: String in candidates:
		if FileAccess.file_exists(cand):
			return cand
	return ""


static func build_install_command(target_dir: String) -> String:
	var clean_dir: String = target_dir.strip_edges()
	if clean_dir.is_empty():
		clean_dir = default_toolchain_steamcmd_dir()
	if is_windows_host():
		var zip_tmp: String = clean_dir.path_join("steamcmd_pkg.zip")
		return "\n".join([
			"New-Item -ItemType Directory -Force -Path '%s' | Out-Null" % clean_dir.replace("'", "''"),
			"Invoke-WebRequest -UseBasicParsing -Uri '%s' -OutFile '%s'" % [URL_WINDOWS, zip_tmp.replace("'", "''")],
			"Expand-Archive -Force -LiteralPath '%s' -DestinationPath '%s'" % [zip_tmp.replace("'", "''"), clean_dir.replace("'", "''")],
			"Remove-Item -Force -LiteralPath '%s'" % zip_tmp.replace("'", "''"),
		])

	var url: String = URL_MACOS if is_macos_host() else URL_LINUX
	var q_dir: String = _shell_quote(clean_dir)
	return "\n".join([
		"mkdir -p %s" % q_dir,
		"curl -fsSL '%s' | tar -xz -C %s" % [url, q_dir],
		"chmod +x %s/steamcmd.sh %s/steamcmd 2>/dev/null || true" % [q_dir, q_dir],
	])


static func _shell_quote(raw: String) -> String:
	return "'" + raw.replace("'", "'\"'\"'") + "'"
