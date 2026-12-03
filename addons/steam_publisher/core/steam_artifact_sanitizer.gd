@tool
class_name SteamArtifactSanitizer
extends RefCounted

## 基于预设 export_path 的导出产物巡检、脏文件清理、符号归档与 macOS 解包器


static func inspect_build_dir(
	project_root: String,
	platform_key: String,
	config: SteamPublishConfig,
	steamcmd_path: String,
	preferred_preset: String = ""
) -> SteamBuildStatus:
	var status := SteamBuildStatus.new()
	status.platform_key = platform_key
	status.steamcmd_path = steamcmd_path
	status.steamcmd_ready = not steamcmd_path.is_empty() and FileAccess.file_exists(steamcmd_path)

	SteamPresetInspector.inspect_preset(project_root, platform_key, config, status, preferred_preset)
	if not status.has_export_path or status.content_dir.is_empty():
		return status
	if not DirAccess.dir_exists_absolute(status.content_dir):
		return status

	var metrics: Dictionary = {"count": 0, "bytes": 0, "mtime": 0}
	_accumulate_dir_metrics(status.content_dir, metrics)
	status.file_count = int(metrics["count"])
	status.total_bytes = int(metrics["bytes"])
	status.latest_mtime = int(metrics["mtime"])

	if status.platform_key == SteamPublishConfig.PLATFORM_MACOS:
		status.ready = DirAccess.dir_exists_absolute(status.entry_path) and status.file_count > 0
	else:
		status.ready = FileAccess.file_exists(status.entry_path) and status.file_count > 0

	if status.platform_key == SteamPublishConfig.PLATFORM_WINDOWS and FileAccess.file_exists(status.entry_path):
		status.has_drm_bind_section = SteamPeInspector.has_bind_section(status.entry_path)

	return status


static func sanitize_build_dir(
	project_root: String,
	platform_key: String,
	config: SteamPublishConfig,
	preferred_preset: String = ""
) -> PackedStringArray:
	var logs := PackedStringArray()
	var layout: SteamPresetInspector.ArtifactLayout = SteamPresetInspector.resolve_artifact_layout(
		project_root,
		platform_key,
		config,
		preferred_preset
	)
	var clean_root: String = project_root.trim_suffix("/").simplify_path()
	if not layout.has_export_path or layout.content_dir.is_empty() or layout.content_dir == clean_root:
		return logs
	if not DirAccess.dir_exists_absolute(layout.content_dir):
		return logs

	var sym_sub: String = (
		"%s/%s" % [config.active_profile().edition_slug(), layout.platform_key]
		if config != null
		else layout.platform_key
	)
	var symbols_dir: String = clean_root.path_join("build/symbols").path_join(sym_sub)
	if layout.platform_key == SteamPublishConfig.PLATFORM_MACOS:
		var app_name: String = layout.entry_path.get_file()
		_unpack_macos_zip_if_needed(layout.content_dir, app_name, logs)
		_ensure_macos_executable_bit(layout.content_dir, app_name)

	_sweep_directory(layout.content_dir, symbols_dir, true, logs)
	return logs


static func _unpack_macos_zip_if_needed(content_dir: String, app_dir_name: String, logs: PackedStringArray) -> void:
	var app_path: String = content_dir.path_join(app_dir_name)
	var zip_path: String = content_dir.path_join(app_dir_name.trim_suffix(".app") + ".zip")
	if DirAccess.dir_exists_absolute(app_path) or not FileAccess.file_exists(zip_path):
		return
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return
	for rel_file: String in reader.get_files():
		var out_path: String = content_dir.path_join(rel_file)
		if rel_file.ends_with("/"):
			DirAccess.make_dir_recursive_absolute(out_path)
			continue
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_buffer(reader.read_file(rel_file))
			f.close()
	reader.close()
	DirAccess.remove_absolute(zip_path)
	logs.append(SteamEditorI18n.t(&"log.unpacked_macos", [zip_path.get_file()]))


static func _ensure_macos_executable_bit(content_dir: String, app_dir_name: String) -> void:
	if OS.get_name() == "Windows":
		return
	var macos_bin_dir: String = content_dir.path_join(app_dir_name).path_join("Contents/MacOS")
	if not DirAccess.dir_exists_absolute(macos_bin_dir):
		return
	var unused: Array = []
	OS.execute("/bin/chmod", PackedStringArray(["-R", "+x", macos_bin_dir]), unused, false)


static func _sweep_directory(
	dir_path: String,
	symbols_dir: String,
	is_root: bool,
	logs: PackedStringArray
) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var entry: String = d.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var full: String = dir_path.path_join(entry)
			if d.current_is_dir():
				if entry.contains("_BackUpThisFolder_"):
					DirAccess.make_dir_recursive_absolute(symbols_dir)
					var dest: String = symbols_dir.path_join(entry)
					DirAccess.rename_absolute(full, dest)
					logs.append(SteamEditorI18n.t(&"log.isolated_sym_dir", [entry]))
				else:
					_sweep_directory(full, symbols_dir, false, logs)
			else:
				_handle_file_entry(full, entry, symbols_dir, is_root, logs)
		entry = d.get_next()
	d.list_dir_end()


static func _handle_file_entry(
	full_path: String,
	file_name: String,
	symbols_dir: String,
	is_root: bool,
	logs: PackedStringArray
) -> void:
	if file_name == ".DS_Store" or file_name == "Thumbs.db":
		DirAccess.remove_absolute(full_path)
		return
	if is_root and file_name == SteamConfigSyncer.STEAM_APPID_FILENAME:
		DirAccess.remove_absolute(full_path)
		logs.append(SteamEditorI18n.t(&"log.stripped_appid"))
		return
	var lower: String = file_name.to_lower()
	if lower.ends_with(".pdb") or lower.ends_with(".sym") or lower.ends_with(".debug") or lower == "shield.map":
		DirAccess.make_dir_recursive_absolute(symbols_dir)
		var dest: String = symbols_dir.path_join(file_name)
		if FileAccess.file_exists(dest):
			DirAccess.remove_absolute(dest)
		DirAccess.rename_absolute(full_path, dest)
		logs.append(SteamEditorI18n.t(&"log.archived_sym", [file_name]))


static func _accumulate_dir_metrics(dir_path: String, metrics: Dictionary) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var entry: String = d.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var full: String = dir_path.path_join(entry)
			if d.current_is_dir():
				if not entry.contains("_BackUpThisFolder_"):
					_accumulate_dir_metrics(full, metrics)
			elif entry != ".DS_Store" and entry != "Thumbs.db":
				metrics["count"] = int(metrics["count"]) + 1
				metrics["bytes"] = int(metrics["bytes"]) + FileAccess.get_size(full)
				var mtime: int = FileAccess.get_modified_time(full)
				if mtime > int(metrics["mtime"]):
					metrics["mtime"] = mtime
		entry = d.get_next()
	d.list_dir_end()
