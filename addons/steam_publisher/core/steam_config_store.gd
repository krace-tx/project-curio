@tool
class_name SteamConfigStore
extends RefCounted

## 项目级发布配置与本机编辑器偏好持久化网关

const PROJECT_CONFIG_REL_PATH: String = "steam_publisher.cfg"
const SETTING_STEAM_USER: String = "filesystem/tools/steam/username"
const SETTING_STEAMCMD_PATH: String = "filesystem/tools/steam/steamcmd_path"
const SETTING_LAST_BRANCH: String = "filesystem/tools/steam/last_branch"
const SETTING_LAST_PLATFORM: String = "filesystem/tools/steam/last_platform"
const SETTING_LAST_PRESET: String = "filesystem/tools/steam/last_preset"


static func resolve_config_path(project_root: String) -> String:
	return project_root.path_join(PROJECT_CONFIG_REL_PATH)


static func load_config(project_root: String) -> SteamPublishConfig:
	var proj_name: String = str(ProjectSettings.get_setting("application/config/name", "Game"))
	var model := SteamPublishConfig.create_for_project(proj_name)
	var cfg_path: String = resolve_config_path(project_root)
	if not FileAccess.file_exists(cfg_path):
		return model

	var cf := ConfigFile.new()
	if cf.load(cfg_path) != OK:
		return model

	var raw_ed: int = clampi(int(cf.get_value("release", "active_edition", int(model.active_edition))), 0, 2)
	model.active_edition = raw_ed as SteamEditionProfile.Edition
	model.offline_mode = bool(cf.get_value("release", "offline_mode", false))
	model.default_branch = str(cf.get_value("release", "default_branch", "")).strip_edges()
	model.open_web_after_upload = bool(cf.get_value("release", "open_web_after_upload", true))

	model.enable_shield_encryption = bool(cf.get_value("security", "enable_shield_encryption", true))
	model.enable_windows_drm_wrap = bool(cf.get_value("security", "enable_windows_drm_wrap", false))
	model.windows_drm_flags = int(cf.get_value("security", "windows_drm_flags", SteamPublishConfig.DRM_FLAGS_COMPAT))

	_read_edition_section(cf, "edition_demo", model.demo_profile)
	_read_edition_section(cf, "edition_full_game", model.full_game_profile)
	_read_edition_section(cf, "edition_spacewar", model.spacewar_profile)
	model.spacewar_profile.app_id = SteamEditionProfile.SPACEWAR_APP_ID
	return model


static func save_config(project_root: String, model: SteamPublishConfig) -> Error:
	var cf := ConfigFile.new()
	cf.set_value("release", "active_edition", int(model.active_edition))
	cf.set_value("release", "offline_mode", model.offline_mode)
	cf.set_value("release", "default_branch", model.default_branch.strip_edges())
	cf.set_value("release", "open_web_after_upload", model.open_web_after_upload)

	cf.set_value("security", "enable_shield_encryption", model.enable_shield_encryption)
	cf.set_value("security", "enable_windows_drm_wrap", model.enable_windows_drm_wrap)
	cf.set_value("security", "windows_drm_flags", model.windows_drm_flags)

	_write_edition_section(cf, "edition_demo", model.demo_profile)
	_write_edition_section(cf, "edition_full_game", model.full_game_profile)
	_write_edition_section(cf, "edition_spacewar", model.spacewar_profile)

	var cfg_path: String = resolve_config_path(project_root)
	DirAccess.make_dir_recursive_absolute(cfg_path.get_base_dir())
	return cf.save(cfg_path)


static func load_editor_pref(key: String, fallback: String = "") -> String:
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if es.has_setting(key):
			return str(es.get_setting(key)).strip_edges()
	if key == SETTING_STEAM_USER:
		var env_user: String = OS.get_environment("STEAM_USER").strip_edges()
		if not env_user.is_empty():
			return env_user
	return fallback


static func save_editor_pref(key: String, val: String) -> void:
	if not Engine.is_editor_hint() or EditorInterface.get_editor_settings() == null:
		return
	var es: EditorSettings = EditorInterface.get_editor_settings()
	es.set_setting(key, val.strip_edges())


static func _read_edition_section(cf: ConfigFile, section: String, profile: SteamEditionProfile) -> void:
	if not cf.has_section(section):
		return
	profile.app_id = maxi(0, int(cf.get_value(section, "app_id", profile.app_id)))
	var raw_name: String = str(cf.get_value(section, "app_name", profile.app_name)).strip_edges()
	if not raw_name.is_empty():
		profile.app_name = raw_name
	profile.windows_depot_id = maxi(0, int(cf.get_value(section, "windows_depot_id", 0)))
	profile.macos_depot_id = maxi(0, int(cf.get_value(section, "macos_depot_id", 0)))
	profile.linux_depot_id = maxi(0, int(cf.get_value(section, "linux_depot_id", 0)))
	profile.windows_preset = str(cf.get_value(section, "windows_preset", "")).strip_edges()
	profile.macos_preset = str(cf.get_value(section, "macos_preset", "")).strip_edges()
	profile.linux_preset = str(cf.get_value(section, "linux_preset", "")).strip_edges()


static func _write_edition_section(cf: ConfigFile, section: String, profile: SteamEditionProfile) -> void:
	cf.set_value(section, "app_id", maxi(0, profile.app_id))
	cf.set_value(section, "app_name", profile.app_name.strip_edges())
	cf.set_value(section, "windows_depot_id", maxi(0, profile.windows_depot_id))
	cf.set_value(section, "macos_depot_id", maxi(0, profile.macos_depot_id))
	cf.set_value(section, "linux_depot_id", maxi(0, profile.linux_depot_id))
	cf.set_value(section, "windows_preset", profile.windows_preset.strip_edges())
	cf.set_value(section, "macos_preset", profile.macos_preset.strip_edges())
	cf.set_value(section, "linux_preset", profile.linux_preset.strip_edges())
