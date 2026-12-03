@tool
class_name SteamConfigSyncer
extends RefCounted

## 唯一事实源外部文件同步器与上传前置防呆门禁

const STEAM_APPID_FILENAME: String = "steam_appid.txt"
const PROJECT_SETTING_GUARD_APP_ID: String = "steam/initialization/app_id"
const PROJECT_SETTING_WISHLIST_APP_ID: String = "steam/store/wishlist_app_id"


static func sync_project_files(project_root: String, config: SteamPublishConfig) -> PackedStringArray:
	var logs := PackedStringArray()
	if config == null or project_root.is_empty():
		return logs

	var target_appid: int = config.active_app_id()
	if _sync_steam_appid_txt(project_root, target_appid):
		logs.append(SteamEditorI18n.t(&"log.synced_appid", [target_appid]))

	if _sync_runtime_project_settings(config):
		logs.append(SteamEditorI18n.t(&"log.synced_guard", [config.runtime_guard_app_id()]))

	return logs


static func validate_for_upload(
	project_root: String,
	config: SteamPublishConfig,
	platform_key: String,
	preferred_preset: String = ""
) -> String:
	if config == null:
		return SteamEditorI18n.t(&"err.no_cfg")

	if config.offline_mode:
		return SteamEditorI18n.t(&"err.offline_locked")

	if config.active_edition == SteamEditionProfile.Edition.SPACEWAR:
		return SteamEditorI18n.t(&"err.spacewar_locked")

	var layout: SteamPresetInspector.ArtifactLayout = SteamPresetInspector.resolve_artifact_layout(
		project_root,
		platform_key,
		config,
		preferred_preset
	)
	var resolved_plat: String = layout.platform_key if not layout.platform_key.is_empty() else platform_key

	var profile: SteamEditionProfile = config.active_profile()
	if profile.app_id <= 0 or profile.app_id == SteamEditionProfile.SPACEWAR_APP_ID:
		return SteamEditorI18n.t(&"err.invalid_appid")

	var depot_id: int = profile.get_depot_id(resolved_plat)
	if depot_id <= 0:
		return SteamEditorI18n.t(&"err.invalid_depot", [resolved_plat])

	if not layout.preset_found:
		return SteamEditorI18n.t(&"err.missing_preset", [resolved_plat])
	if layout.root_dir_conflict:
		return SteamEditorI18n.t(&"err.root_export_path", [layout.preset_name])
	if not layout.has_export_path:
		return SteamEditorI18n.t(&"err.missing_export_path", [layout.preset_name])
	if not DirAccess.dir_exists_absolute(layout.content_dir):
		return SteamEditorI18n.t(&"err.missing_build_dir", [layout.display_dir])

	return ""


static func _sync_steam_appid_txt(project_root: String, app_id: int) -> bool:
	if app_id <= 0:
		return false
	var path: String = project_root.path_join(STEAM_APPID_FILENAME)
	var expected: String = str(app_id)
	if FileAccess.file_exists(path):
		var current: String = FileAccess.get_file_as_string(path).strip_edges()
		if current == expected:
			return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(expected)
	f.close()
	return true


static func _sync_runtime_project_settings(config: SteamPublishConfig) -> bool:
	var changed: bool = false
	var guard_id: int = config.runtime_guard_app_id()
	var wishlist_id: int = config.store_wishlist_app_id()

	var cur_guard: int = int(ProjectSettings.get_setting(PROJECT_SETTING_GUARD_APP_ID, 0))
	if cur_guard != guard_id:
		ProjectSettings.set_setting(PROJECT_SETTING_GUARD_APP_ID, guard_id)
		ProjectSettings.set_initial_value(PROJECT_SETTING_GUARD_APP_ID, 0)
		changed = true

	var cur_wish: int = int(ProjectSettings.get_setting(PROJECT_SETTING_WISHLIST_APP_ID, 0))
	if cur_wish != wishlist_id:
		ProjectSettings.set_setting(PROJECT_SETTING_WISHLIST_APP_ID, wishlist_id)
		ProjectSettings.set_initial_value(PROJECT_SETTING_WISHLIST_APP_ID, 0)
		changed = true

	if changed:
		ProjectSettings.save()
	return changed
