@tool
class_name SteamPublisherService
extends RefCounted

## Steamworks 跨端导出、产物净化、DRM 加壳与 SteamPipe 上传编排门面


class StartOutcome extends RefCounted:
	var started: bool = false
	var launched_external: bool = false
	var task_title: String = ""
	var error_message: String = ""
	var immediate_logs: PackedStringArray = PackedStringArray()


class PollOutcome extends RefCounted:
	var lines: PackedStringArray = PackedStringArray()
	var finished: bool = false
	var exit_code: int = 0
	var task_title: String = ""
	var post_logs: PackedStringArray = PackedStringArray()


enum _TaskKind {
	NONE = 0,
	INSTALL_STEAMCMD = 1,
	EXPORT_BUILD = 2,
	UPLOAD_BUILD = 3,
}

var _project_root: String = ""
var _config: SteamPublishConfig = null
var _runner: SteamShellRunner = SteamShellRunner.new()
var _active_kind: _TaskKind = _TaskKind.NONE
var _active_title: String = ""
var _active_platform: String = SteamPublishConfig.PLATFORM_WINDOWS
var _active_preset: String = ""
var _post_upload_url: String = ""


func _init(project_root: String = "") -> void:
	_project_root = project_root if not project_root.is_empty() else ProjectSettings.globalize_path("res://").trim_suffix("/")
	_config = SteamConfigStore.load_config(_project_root)


func project_root() -> String:
	return _project_root


func config() -> SteamPublishConfig:
	return _config


func is_busy() -> bool:
	return _runner.is_running()


func active_task_title() -> String:
	return _active_title


func shutdown() -> void:
	_runner.shutdown()


func reload_config() -> SteamPublishConfig:
	_config = SteamConfigStore.load_config(_project_root)
	return _config


func save_and_sync(custom_steamcmd_path: String = "") -> PackedStringArray:
	var logs := PackedStringArray()
	if not custom_steamcmd_path.is_empty():
		SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_STEAMCMD_PATH, custom_steamcmd_path)
	if SteamConfigStore.save_config(_project_root, _config) == OK:
		logs.append(SteamEditorI18n.t(&"log.saved_cfg", [SteamConfigStore.PROJECT_CONFIG_REL_PATH]))
	var sync_logs: PackedStringArray = SteamConfigSyncer.sync_project_files(_project_root, _config)
	logs.append_array(sync_logs)
	return logs


func inspect_platform(
	platform_key: String,
	custom_steamcmd_path: String = "",
	preferred_preset: String = ""
) -> SteamBuildStatus:
	var pref_cmd: String = custom_steamcmd_path.strip_edges()
	if pref_cmd.is_empty():
		pref_cmd = SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_STEAMCMD_PATH, "")
	var resolved_cmd: String = SteamCmdLocator.locate(_project_root, pref_cmd)
	return SteamArtifactSanitizer.inspect_build_dir(
		_project_root,
		platform_key,
		_config,
		resolved_cmd,
		preferred_preset
	)


func generate_default_description() -> String:
	var dt: String = Time.get_datetime_string_from_system(false, true).substr(0, 16)
	var git_hash: String = _read_git_short_hash()
	return "Build %s [%s]" % [dt, git_hash]


func partner_builds_url() -> String:
	var app_id: int = _config.active_app_id()
	return "https://partner.steamgames.com/apps/builds/%d" % app_id


func resolve_content_dir(platform_key: String, preferred_preset: String = "") -> String:
	return SteamPresetInspector.resolve_artifact_layout(
		_project_root,
		platform_key,
		_config,
		preferred_preset
	).content_dir


func stop_task() -> void:
	_runner.stop()


func start_install_steamcmd(target_dir: String = "") -> StartOutcome:
	var out := StartOutcome.new()
	if is_busy():
		out.error_message = SteamEditorI18n.t(&"err.busy")
		return out
	var dest: String = target_dir.strip_edges()
	if dest.is_empty():
		dest = SteamCmdLocator.default_toolchain_steamcmd_dir()
	var script: String = SteamCmdLocator.build_install_command(dest)
	_active_kind = _TaskKind.INSTALL_STEAMCMD
	_active_title = SteamEditorI18n.t(&"task.install_cmd")
	out.task_title = _active_title
	out.immediate_logs.append(SteamEditorI18n.t(&"log.install_dest", [dest]))
	out.started = _runner.start_pipe(script)
	if not out.started:
		out.error_message = SteamEditorI18n.t(&"err.pipe_fail")
	return out


func start_export_build(
	platform_key: String,
	force_align_preset: bool = false,
	preferred_preset: String = ""
) -> StartOutcome:
	var out := StartOutcome.new()
	if is_busy():
		out.error_message = SteamEditorI18n.t(&"err.busy")
		return out

	out.immediate_logs.append_array(save_and_sync())
	if force_align_preset:
		out.immediate_logs.append_array(
			SteamPresetInspector.align_preset_for_export(_project_root, platform_key, _config, preferred_preset)
		)

	var status: SteamBuildStatus = inspect_platform(platform_key, "", preferred_preset)
	if not status.preset_found or status.preset_name.is_empty():
		out.error_message = SteamEditorI18n.t(&"err.missing_preset", [status.platform_key])
		return out
	if status.root_dir_conflict:
		out.error_message = SteamEditorI18n.t(&"err.root_export_path", [status.preset_name])
		return out
	if not status.has_export_path or status.export_target_path.is_empty():
		out.error_message = SteamEditorI18n.t(&"err.missing_export_path", [status.preset_name])
		return out
	if status.platform_key == SteamPublishConfig.PLATFORM_MACOS and status.bundle_identifier.is_empty():
		out.error_message = SteamEditorI18n.t(&"err.missing_bundle_id", [status.preset_name])
		return out
	for warn_msg: String in status.preset_warnings:
		out.immediate_logs.append("⚠ " + warn_msg)

	var out_path: String = status.export_target_path
	DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())

	var godot_bin: String = OS.get_executable_path()
	var script: String = _build_godot_export_command(godot_bin, status.preset_name, out_path)

	_active_kind = _TaskKind.EXPORT_BUILD
	_active_platform = status.platform_key
	_active_preset = status.preset_name
	_active_title = SteamEditorI18n.t(&"task.export_fmt", [status.preset_name])
	out.task_title = _active_title
	out.immediate_logs.append(SteamEditorI18n.t(&"log.export_dest", [out_path]))
	out.started = _runner.start_pipe(script)
	if not out.started:
		out.error_message = SteamEditorI18n.t(&"err.pipe_fail")
	return out


func start_upload(req: SteamPublishRequest, custom_steamcmd_path: String = "") -> StartOutcome:
	var out := StartOutcome.new()
	if is_busy():
		out.error_message = SteamEditorI18n.t(&"err.busy")
		return out

	var clean_user: String = req.steam_username.strip_edges()
	if clean_user.is_empty():
		out.error_message = SteamEditorI18n.t(&"err.missing_user")
		return out

	var validation_err: String = SteamConfigSyncer.validate_for_upload(
		_project_root,
		_config,
		req.platform_key,
		req.preset_name
	)
	if not validation_err.is_empty():
		out.error_message = validation_err
		return out

	var status: SteamBuildStatus = inspect_platform(req.platform_key, custom_steamcmd_path, req.preset_name)
	req.platform_key = status.platform_key
	if not status.steamcmd_ready:
		out.error_message = SteamEditorI18n.t(&"err.missing_cmd")
		return out

	out.immediate_logs.append_array(save_and_sync(custom_steamcmd_path))
	out.immediate_logs.append_array(
		SteamArtifactSanitizer.sanitize_build_dir(_project_root, req.platform_key, _config, req.preset_name)
	)

	status = inspect_platform(req.platform_key, custom_steamcmd_path, req.preset_name)
	if not status.ready:
		out.error_message = SteamEditorI18n.t(&"err.missing_entry", [status.entry_path.get_file()])
		return out

	SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_STEAM_USER, clean_user)
	SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_LAST_BRANCH, req.target_branch)
	SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_LAST_PLATFORM, req.platform_key)
	if not status.preset_name.is_empty():
		SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_LAST_PRESET, status.preset_name)

	if req.build_description.strip_edges().is_empty():
		req.build_description = generate_default_description()

	var drm_in: String = ""
	var drm_out: String = ""
	if (
		req.platform_key == SteamPublishConfig.PLATFORM_WINDOWS
		and not req.preview_only
		and _config.enable_windows_drm_wrap
	):
		if status.embed_pck_enabled:
			out.error_message = SteamEditorI18n.t(&"err.embed_pck_drm")
			return out
		if status.has_drm_bind_section:
			out.immediate_logs.append(SteamEditorI18n.t(&"log.drm_exists"))
		else:
			var sym_sub: String = "%s/windows" % _config.active_profile().edition_slug()
			var sym_dir: String = _project_root.path_join("build/symbols").path_join(sym_sub)
			drm_in = SteamPeInspector.archive_unwrapped_exe(status.entry_path, sym_dir)
			if drm_in.is_empty():
				out.error_message = SteamEditorI18n.t(&"err.drm_backup_fail")
				return out
			drm_out = status.entry_path
			out.immediate_logs.append(SteamEditorI18n.t(&"log.drm_backup", [drm_in.get_file()]))

	var app_vdf: String = SteamVdfRenderer.render_vdf_pair(_project_root, _config, req)
	if app_vdf.is_empty():
		out.error_message = SteamEditorI18n.t(&"err.vdf_fail")
		return out
	out.immediate_logs.append(SteamEditorI18n.t(&"log.vdf_ready", [app_vdf.get_file()]))

	var cmd_line: String = _build_steamcmd_invocation(
		status.steamcmd_path,
		clean_user,
		_config.active_profile().app_id,
		drm_in,
		drm_out,
		_config.windows_drm_flags,
		app_vdf
	)
	var web_url: String = partner_builds_url() if req.open_web_after and not req.preview_only else ""

	if req.interactive_terminal:
		if SteamShellRunner.launch_interactive_terminal(_project_root, cmd_line, web_url):
			out.launched_external = true
			out.immediate_logs.append(SteamEditorI18n.t(&"log.term_launched"))
		else:
			out.error_message = SteamEditorI18n.t(&"err.term_fail")
		return out

	_active_kind = _TaskKind.UPLOAD_BUILD
	_active_platform = req.platform_key
	_active_title = SteamEditorI18n.t(&"task.upload_fmt", [req.platform_key])
	_post_upload_url = web_url
	out.task_title = _active_title
	out.started = _runner.start_pipe(cmd_line)
	if not out.started:
		out.error_message = SteamEditorI18n.t(&"err.pipe_fail")
	return out


func poll_task() -> PollOutcome:
	var res := PollOutcome.new()
	var upd: SteamShellRunner.Update = _runner.poll_updates()
	res.lines = upd.lines
	res.finished = upd.finished
	res.exit_code = upd.exit_code
	res.task_title = _active_title
	if not upd.finished:
		return res

	if _active_kind == _TaskKind.EXPORT_BUILD and upd.exit_code == 0:
		var san_logs: PackedStringArray = SteamArtifactSanitizer.sanitize_build_dir(
			_project_root,
			_active_platform,
			_config,
			_active_preset
		)
		res.post_logs.append_array(san_logs)
	elif _active_kind == _TaskKind.INSTALL_STEAMCMD and upd.exit_code == 0:
		var installed_bin: String = SteamCmdLocator.expected_binary_in_dir(SteamCmdLocator.default_toolchain_steamcmd_dir())
		if FileAccess.file_exists(installed_bin):
			SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_STEAMCMD_PATH, installed_bin)
			res.post_logs.append(SteamEditorI18n.t(&"log.cmd_ready", [installed_bin]))
	elif _active_kind == _TaskKind.UPLOAD_BUILD and upd.exit_code == 0 and not _post_upload_url.is_empty():
		OS.shell_open(_post_upload_url)
		_post_upload_url = ""

	_active_kind = _TaskKind.NONE
	_active_title = ""
	return res


func _build_godot_export_command(godot_bin: String, preset_name: String, out_path: String) -> String:
	if SteamCmdLocator.is_windows_host():
		return "& '%s' --headless --path '%s' --export-release '%s' '%s'" % [
			godot_bin.replace("'", "''"),
			_project_root.replace("'", "''"),
			preset_name.replace("'", "''"),
			out_path.replace("'", "''"),
		]
	return "%s --headless --path %s --export-release %s %s" % [
		_sh_quote(godot_bin),
		_sh_quote(_project_root),
		_sh_quote(preset_name),
		_sh_quote(out_path),
	]


func _build_steamcmd_invocation(
	steamcmd_bin: String,
	user: String,
	app_id: int,
	drm_in: String,
	drm_out: String,
	drm_flags: int,
	app_vdf: String
) -> String:
	if SteamCmdLocator.is_windows_host():
		if not drm_in.is_empty():
			return "\"%s\" +login \"%s\" +drm_wrap %d \"%s\" \"%s\" drmtoolp %d +run_app_build \"%s\" +quit" % [
				steamcmd_bin, user, app_id, drm_in, drm_out, drm_flags, app_vdf
			]
		return "\"%s\" +login \"%s\" +run_app_build \"%s\" +quit" % [steamcmd_bin, user, app_vdf]

	if not drm_in.is_empty():
		return "%s +login %s +drm_wrap %d %s %s drmtoolp %d +run_app_build %s +quit" % [
			_sh_quote(steamcmd_bin),
			_sh_quote(user),
			app_id,
			_sh_quote(drm_in),
			_sh_quote(drm_out),
			drm_flags,
			_sh_quote(app_vdf),
		]
	return "%s +login %s +run_app_build %s +quit" % [
		_sh_quote(steamcmd_bin),
		_sh_quote(user),
		_sh_quote(app_vdf),
	]


func _read_git_short_hash() -> String:
	var out: Array = []
	var rc: int = OS.execute("git", PackedStringArray(["-C", _project_root, "rev-parse", "--short", "HEAD"]), out, true)
	if rc == 0 and not out.is_empty():
		var text: String = str(out[0]).strip_edges()
		if not text.is_empty():
			return text
	return "nogit"


static func _sh_quote(raw: String) -> String:
	return "'" + raw.replace("'", "'\"'\"'") + "'"
