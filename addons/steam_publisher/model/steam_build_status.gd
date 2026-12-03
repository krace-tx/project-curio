@tool
class_name SteamBuildStatus
extends RefCounted

## 目标平台导出预设与构建产物只读体检快照

var platform_key: String = SteamPublishConfig.PLATFORM_WINDOWS
var available_presets: PackedStringArray = PackedStringArray()
var preset_name: String = ""
var preset_found: bool = false
var has_export_path: bool = false
var root_dir_conflict: bool = false
var embed_pck_enabled: bool = false
var shield_enabled: bool = false
var bundle_identifier: String = ""
var preset_warnings: PackedStringArray = PackedStringArray()

var content_dir: String = ""
var display_dir: String = ""
var entry_path: String = ""
var export_target_path: String = ""
var ready: bool = false
var file_count: int = 0
var total_bytes: int = 0
var latest_mtime: int = 0
var has_drm_bind_section: bool = false

var steamcmd_path: String = ""
var steamcmd_ready: bool = false


func formatted_size() -> String:
	if total_bytes < 1024:
		return "%d B" % total_bytes
	if total_bytes < 1024 * 1024:
		return "%.1f KB" % (float(total_bytes) / 1024.0)
	if total_bytes < 1024 * 1024 * 1024:
		return "%.2f MB" % (float(total_bytes) / (1024.0 * 1024.0))
	return "%.2f GB" % (float(total_bytes) / (1024.0 * 1024.0 * 1024.0))


func formatted_mtime() -> String:
	if latest_mtime <= 0:
		return "--"
	return Time.get_datetime_string_from_unix_time(latest_mtime, true)
