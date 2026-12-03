@tool
class_name SteamPresetInspector
extends RefCounted

## 直接从 export_presets.cfg 解析桌面预设列表、反推所属平台并执行只读合规体检

const PRESETS_FILENAME: String = "export_presets.cfg"


class PresetEntry extends RefCounted:
	var index: int = -1
	var name: String = ""
	var godot_platform: String = ""
	var platform_key: String = ""
	var export_path: String = ""
	var is_runnable: bool = false


class ArtifactLayout extends RefCounted:
	var preset_found: bool = false
	var preset_name: String = ""
	var platform_key: String = SteamPublishConfig.PLATFORM_WINDOWS
	var has_export_path: bool = false
	var root_dir_conflict: bool = false
	var content_dir: String = ""
	var display_dir: String = ""
	var entry_path: String = ""
	var export_target_path: String = ""


static func platform_key_from_godot(godot_platform: String) -> String:
	match godot_platform:
		"Windows Desktop":
			return SteamPublishConfig.PLATFORM_WINDOWS
		"macOS":
			return SteamPublishConfig.PLATFORM_MACOS
		"Linux", "Linux/X11":
			return SteamPublishConfig.PLATFORM_LINUX
	return ""


static func host_default_platform() -> String:
	match OS.get_name():
		"macOS":
			return SteamPublishConfig.PLATFORM_MACOS
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			return SteamPublishConfig.PLATFORM_LINUX
	return SteamPublishConfig.PLATFORM_WINDOWS


static func list_desktop_presets(project_root: String) -> Array[PresetEntry]:
	var entries: Array[PresetEntry] = []
	var cf := _load_presets_cf(project_root)
	if cf == null:
		return entries

	var runnable_names: Dictionary = {}
	if cf.has_section("runnable_presets"):
		for k: String in cf.get_section_keys("runnable_presets"):
			runnable_names[k] = str(cf.get_value("runnable_presets", k, "")).strip_edges()

	var all_desktop: Array[PresetEntry] = []
	for sec: String in cf.get_sections():
		if sec.ends_with(".options") or not sec.begins_with("preset."):
			continue
		var g_plat: String = str(cf.get_value(sec, "platform", "")).strip_edges()
		var p_key: String = platform_key_from_godot(g_plat)
		if p_key.is_empty():
			continue
		var pname: String = str(cf.get_value(sec, "name", "")).strip_edges()
		if pname.is_empty():
			continue
		var item := PresetEntry.new()
		item.index = int(sec.trim_prefix("preset."))
		item.name = pname
		item.godot_platform = g_plat
		item.platform_key = p_key
		item.export_path = str(cf.get_value(sec, "export_path", "")).strip_edges()
		item.is_runnable = (str(runnable_names.get(g_plat, "")) == pname)
		all_desktop.append(item)
		if not bool(cf.get_value(sec, "dedicated_server", false)):
			entries.append(item)
	return entries if not entries.is_empty() else all_desktop


static func resolve_preset_entry(
	project_root: String,
	preferred_preset: String,
	fallback_platform: String,
	config: SteamPublishConfig
) -> PresetEntry:
	var entries: Array[PresetEntry] = list_desktop_presets(project_root)
	if entries.is_empty():
		return null

	var clean_pref: String = preferred_preset.strip_edges()
	if not clean_pref.is_empty():
		for e: PresetEntry in entries:
			if e.name == clean_pref:
				return e

	var target_plat: String = fallback_platform if not fallback_platform.is_empty() else host_default_platform()
	if config != null:
		var prof_saved: String = config.active_profile().get_preset_name(target_plat)
		if not prof_saved.is_empty():
			for e2: PresetEntry in entries:
				if e2.name == prof_saved:
					return e2

	for e3: PresetEntry in entries:
		if e3.platform_key == target_plat and e3.is_runnable:
			return e3
	for e4: PresetEntry in entries:
		if e4.platform_key == target_plat:
			return e4
	for e5: PresetEntry in entries:
		if e5.is_runnable:
			return e5
	return entries[0]


static func inspect_preset(
	project_root: String,
	platform_key: String,
	config: SteamPublishConfig,
	status: SteamBuildStatus,
	preferred_preset: String = ""
) -> void:
	var cf := _load_presets_cf(project_root)
	if cf == null:
		status.platform_key = platform_key if not platform_key.is_empty() else host_default_platform()
		return

	var entries: Array[PresetEntry] = list_desktop_presets(project_root)
	var names := PackedStringArray()
	for entry: PresetEntry in entries:
		names.append(entry.name)
	status.available_presets = names

	var chosen: PresetEntry = resolve_preset_entry(project_root, preferred_preset, platform_key, config)
	if chosen == null:
		status.platform_key = platform_key if not platform_key.is_empty() else host_default_platform()
		return

	var sec: String = "preset.%d" % chosen.index
	var opt_sec: String = sec + ".options"
	status.platform_key = chosen.platform_key
	status.preset_found = true
	status.preset_name = chosen.name
	status.embed_pck_enabled = bool(cf.get_value(opt_sec, "binary_format/embed_pck", false))
	status.shield_enabled = bool(cf.get_value(opt_sec, "shield/enable", false))
	status.bundle_identifier = str(cf.get_value(opt_sec, "application/bundle_identifier", "")).strip_edges()

	var layout: ArtifactLayout = _build_layout_from_raw(
		project_root,
		chosen.platform_key,
		chosen.name,
		chosen.export_path
	)
	status.has_export_path = layout.has_export_path
	status.root_dir_conflict = layout.root_dir_conflict
	status.content_dir = layout.content_dir
	status.display_dir = layout.display_dir
	status.entry_path = layout.entry_path
	status.export_target_path = layout.export_target_path

	if layout.root_dir_conflict:
		status.preset_warnings.append(SteamEditorI18n.t(&"warn.root_export_path"))
	if config == null:
		return
	if cf.has_section_key(opt_sec, "shield/enable") and status.shield_enabled != config.enable_shield_encryption:
		status.preset_warnings.append(SteamEditorI18n.t(&"warn.shield_mismatch"))
	if chosen.platform_key == SteamPublishConfig.PLATFORM_WINDOWS:
		if config.enable_windows_drm_wrap and status.embed_pck_enabled:
			status.preset_warnings.append(SteamEditorI18n.t(&"warn.embed_pck"))
		var is_formal: bool = config.active_edition != SteamEditionProfile.Edition.SPACEWAR and not config.offline_mode
		if is_formal and int(cf.get_value(opt_sec, "debug/export_console_wrapper", 1)) != 0:
			status.preset_warnings.append(SteamEditorI18n.t(&"warn.console_wrapper"))
	elif chosen.platform_key == SteamPublishConfig.PLATFORM_MACOS and status.bundle_identifier.is_empty():
		status.preset_warnings.append(SteamEditorI18n.t(&"warn.missing_bundle_id"))


static func resolve_artifact_layout(
	project_root: String,
	platform_key: String,
	config: SteamPublishConfig,
	preferred_preset: String = ""
) -> ArtifactLayout:
	var chosen: PresetEntry = resolve_preset_entry(project_root, preferred_preset, platform_key, config)
	if chosen == null:
		var empty := ArtifactLayout.new()
		empty.platform_key = platform_key if not platform_key.is_empty() else host_default_platform()
		return empty
	return _build_layout_from_raw(project_root, chosen.platform_key, chosen.name, chosen.export_path)


static func align_preset_for_export(
	project_root: String,
	platform_key: String,
	config: SteamPublishConfig,
	preferred_preset: String = ""
) -> PackedStringArray:
	var logs := PackedStringArray()
	var cf := _load_presets_cf(project_root)
	if cf == null or config == null:
		return logs

	var chosen: PresetEntry = resolve_preset_entry(project_root, preferred_preset, platform_key, config)
	if chosen == null:
		return logs

	var sec: String = "preset.%d" % chosen.index
	var opt_sec: String = sec + ".options"
	var dirty: bool = false

	for enc_key: String in ["encrypt_pck", "encrypt_directory"]:
		if bool(cf.get_value(sec, enc_key, false)):
			cf.set_value(sec, enc_key, false)
			dirty = true

	if cf.has_section_key(opt_sec, "shield/enable"):
		if bool(cf.get_value(opt_sec, "shield/enable", true)) != config.enable_shield_encryption:
			cf.set_value(opt_sec, "shield/enable", config.enable_shield_encryption)
			dirty = true
			logs.append(SteamEditorI18n.t(&"log.synced_shield", [str(config.enable_shield_encryption)]))

	if chosen.platform_key == SteamPublishConfig.PLATFORM_WINDOWS:
		if config.enable_windows_drm_wrap and bool(cf.get_value(opt_sec, "binary_format/embed_pck", false)):
			cf.set_value(opt_sec, "binary_format/embed_pck", false)
			dirty = true
			logs.append(SteamEditorI18n.t(&"log.disabled_embed"))
		var is_formal: bool = config.active_edition != SteamEditionProfile.Edition.SPACEWAR and not config.offline_mode
		if is_formal and int(cf.get_value(opt_sec, "debug/export_console_wrapper", 1)) != 0:
			cf.set_value(opt_sec, "debug/export_console_wrapper", 0)
			dirty = true
			logs.append(SteamEditorI18n.t(&"log.disabled_console"))
	elif chosen.platform_key == SteamPublishConfig.PLATFORM_MACOS:
		var bundle_id: String = str(cf.get_value(opt_sec, "application/bundle_identifier", "")).strip_edges()
		if bundle_id.is_empty():
			var slug: String = SteamPublishConfig.sanitize_executable_stem(config.active_profile().app_name).to_lower()
			var generated_id: String = "com.steam." + slug
			cf.set_value(opt_sec, "application/bundle_identifier", generated_id)
			dirty = true
			logs.append(SteamEditorI18n.t(&"log.filled_bundle_id", [generated_id]))

	if dirty:
		cf.save(project_root.path_join(PRESETS_FILENAME))
	return logs


static func _build_layout_from_raw(
	project_root: String,
	platform_key: String,
	preset_name: String,
	raw_export: String
) -> ArtifactLayout:
	var layout := ArtifactLayout.new()
	layout.preset_found = true
	layout.preset_name = preset_name
	layout.platform_key = platform_key
	if raw_export.is_empty():
		return layout

	var clean_root: String = project_root.trim_suffix("/").simplify_path()
	var abs_target: String = (
		raw_export.simplify_path()
		if raw_export.is_absolute_path()
		else clean_root.path_join(raw_export).simplify_path()
	)
	var base_dir: String = abs_target.get_base_dir()
	if base_dir.is_empty() or base_dir == clean_root:
		layout.root_dir_conflict = true
		return layout

	layout.has_export_path = true
	layout.content_dir = base_dir
	var prefix: String = clean_root + "/"
	layout.display_dir = base_dir.trim_prefix(prefix) if base_dir.begins_with(prefix) else base_dir

	if platform_key == SteamPublishConfig.PLATFORM_MACOS:
		if abs_target.ends_with(".zip"):
			layout.entry_path = abs_target.trim_suffix(".zip") + ".app"
			layout.export_target_path = abs_target
			return layout
		if abs_target.ends_with(".app") and OS.get_name() != "macOS":
			layout.entry_path = abs_target
			layout.export_target_path = abs_target.trim_suffix(".app") + ".zip"
			return layout
	layout.entry_path = abs_target
	layout.export_target_path = abs_target
	return layout


static func _load_presets_cf(project_root: String) -> ConfigFile:
	var presets_path: String = project_root.path_join(PRESETS_FILENAME)
	if not FileAccess.file_exists(presets_path):
		return null
	var cf := ConfigFile.new()
	return cf if cf.load(presets_path) == OK else null
