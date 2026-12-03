@tool
class_name SteamPublishConfig
extends RefCounted

## 项目级 Steamworks 发行唯一事实源模型

const DRM_FLAGS_NORMAL: int = 0
const DRM_FLAGS_COMPAT: int = 6

const PLATFORM_WINDOWS: String = "windows"
const PLATFORM_MACOS: String = "macos"
const PLATFORM_LINUX: String = "linux"

var active_edition: SteamEditionProfile.Edition = SteamEditionProfile.Edition.SPACEWAR
var offline_mode: bool = false
var default_branch: String = ""
var enable_shield_encryption: bool = true
var enable_windows_drm_wrap: bool = false
var windows_drm_flags: int = DRM_FLAGS_COMPAT
var open_web_after_upload: bool = true

var demo_profile: SteamEditionProfile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.DEMO)
var full_game_profile: SteamEditionProfile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.FULL_GAME)
var spacewar_profile: SteamEditionProfile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.SPACEWAR)


static func create_for_project(project_name: String) -> SteamPublishConfig:
	var cfg := SteamPublishConfig.new()
	var slug: String = sanitize_executable_stem(project_name)
	cfg.demo_profile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.DEMO, slug + "Demo")
	cfg.full_game_profile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.FULL_GAME, slug)
	cfg.spacewar_profile = SteamEditionProfile.create_default(SteamEditionProfile.Edition.SPACEWAR, slug)
	return cfg


static func sanitize_executable_stem(raw_name: String) -> String:
	var regex := RegEx.new()
	regex.compile("[^A-Za-z0-9_-]")
	var cleaned: String = regex.sub(raw_name.strip_edges().replace(" ", ""), "", true)
	return cleaned if not cleaned.is_empty() else "Game"


func get_profile(edition: SteamEditionProfile.Edition) -> SteamEditionProfile:
	match edition:
		SteamEditionProfile.Edition.DEMO:
			return demo_profile
		SteamEditionProfile.Edition.FULL_GAME:
			return full_game_profile
		SteamEditionProfile.Edition.SPACEWAR:
			return spacewar_profile
	return spacewar_profile


func active_profile() -> SteamEditionProfile:
	return get_profile(active_edition)


func active_app_id() -> int:
	var id: int = active_profile().app_id
	return id if id > 0 else SteamEditionProfile.SPACEWAR_APP_ID


func runtime_guard_app_id() -> int:
	# 离线免验或联调档位写 0，使运行时鉴权模块跳过客户端强制重启拉起
	if offline_mode or active_edition == SteamEditionProfile.Edition.SPACEWAR:
		return 0
	return maxi(0, active_profile().app_id)


func store_wishlist_app_id() -> int:
	return full_game_profile.app_id if full_game_profile.app_id > 0 else active_app_id()
