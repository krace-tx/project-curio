@tool
class_name SteamEditionProfile
extends RefCounted

## 单个发行版本档位的平台标识、仓库映射与导出预设契约

enum Edition {
	DEMO = 0,
	FULL_GAME = 1,
	SPACEWAR = 2,
}

const SPACEWAR_APP_ID: int = 480

var edition: Edition = Edition.SPACEWAR
var app_id: int = SPACEWAR_APP_ID
var app_name: String = "Game"
var windows_depot_id: int = 0
var macos_depot_id: int = 0
var linux_depot_id: int = 0
var windows_preset: String = ""
var macos_preset: String = ""
var linux_preset: String = ""


static func create_default(target_edition: Edition, project_slug: String = "Game") -> SteamEditionProfile:
	var profile := SteamEditionProfile.new()
	profile.edition = target_edition
	profile.app_name = project_slug
	match target_edition:
		Edition.DEMO:
			profile.app_id = 0
		Edition.FULL_GAME:
			profile.app_id = 0
		Edition.SPACEWAR:
			profile.app_id = SPACEWAR_APP_ID
	return profile


func edition_slug() -> String:
	match edition:
		Edition.DEMO:
			return "demo"
		Edition.FULL_GAME:
			return "full_game"
		Edition.SPACEWAR:
			return "spacewar"
	return "spacewar"


func get_depot_id(platform_key: String) -> int:
	match platform_key:
		"windows":
			return windows_depot_id
		"macos":
			return macos_depot_id
		"linux":
			return linux_depot_id
	return 0


func set_depot_id(platform_key: String, depot_id: int) -> void:
	var clean_id: int = maxi(0, depot_id)
	match platform_key:
		"windows":
			windows_depot_id = clean_id
		"macos":
			macos_depot_id = clean_id
		"linux":
			linux_depot_id = clean_id


func get_preset_name(platform_key: String) -> String:
	match platform_key:
		"windows":
			return windows_preset
		"macos":
			return macos_preset
		"linux":
			return linux_preset
	return ""


func set_preset_name(platform_key: String, preset_name: String) -> void:
	var clean_name: String = preset_name.strip_edges()
	match platform_key:
		"windows":
			windows_preset = clean_name
		"macos":
			macos_preset = clean_name
		"linux":
			linux_preset = clean_name


func to_dict() -> Dictionary:
	return {
		"edition": int(edition),
		"app_id": app_id,
		"app_name": app_name,
		"windows_depot_id": windows_depot_id,
		"macos_depot_id": macos_depot_id,
		"linux_depot_id": linux_depot_id,
		"windows_preset": windows_preset,
		"macos_preset": macos_preset,
		"linux_preset": linux_preset,
	}


static func from_dict(data: Dictionary, fallback_edition: Edition) -> SteamEditionProfile:
	var profile := create_default(fallback_edition)
	profile.app_id = maxi(0, int(data.get("app_id", profile.app_id)))
	var raw_name: String = str(data.get("app_name", profile.app_name)).strip_edges()
	if not raw_name.is_empty():
		profile.app_name = raw_name
	profile.windows_depot_id = maxi(0, int(data.get("windows_depot_id", 0)))
	profile.macos_depot_id = maxi(0, int(data.get("macos_depot_id", 0)))
	profile.linux_depot_id = maxi(0, int(data.get("linux_depot_id", 0)))
	profile.windows_preset = str(data.get("windows_preset", "")).strip_edges()
	profile.macos_preset = str(data.get("macos_preset", "")).strip_edges()
	profile.linux_preset = str(data.get("linux_preset", "")).strip_edges()
	return profile
