extends SceneTree

## CI 与命令行无头构建及 SteamPipe 上传入口


func _initialize() -> void:
	if root != null:
		var app_node: Node = root.get_node_or_null("App")
		if app_node != null:
			app_node.set("_boot_done", true)

	var exit_code: int = _run_cli(OS.get_cmdline_user_args())
	quit(exit_code)


func _run_cli(args: PackedStringArray) -> int:
	var opts: Dictionary = _parse_args(args)
	if bool(opts.get("help", false)):
		_print_usage()
		return 0

	var project_root: String = ProjectSettings.globalize_path("res://").trim_suffix("/")
	var svc := SteamPublisherService.new(project_root)
	var cfg: SteamPublishConfig = svc.config()

	var edition_arg: String = str(opts.get("edition", "")).to_lower()
	if edition_arg == "demo":
		cfg.active_edition = SteamEditionProfile.Edition.DEMO
	elif edition_arg == "full" or edition_arg == "full_game":
		cfg.active_edition = SteamEditionProfile.Edition.FULL_GAME
	elif edition_arg == "spacewar":
		cfg.active_edition = SteamEditionProfile.Edition.SPACEWAR

	var preset_override: String = str(opts.get("preset", "")).strip_edges()
	var platform_key: String = _normalize_platform(str(opts.get("platform", "")))
	if platform_key.is_empty() and not preset_override.is_empty():
		platform_key = svc.inspect_platform(SteamPublishConfig.PLATFORM_WINDOWS, "", preset_override).platform_key
	if platform_key.is_empty():
		platform_key = SteamPublishConfig.PLATFORM_MACOS if OS.get_name() == "macOS" else SteamPublishConfig.PLATFORM_WINDOWS
	if opts.has("platform") and _normalize_platform(str(opts.get("platform", ""))).is_empty():
		printerr("[SteamCLI] 不支持的目标平台参数")
		return 1

	if not preset_override.is_empty():
		cfg.active_profile().set_preset_name(platform_key, preset_override)

	if bool(opts.get("export", false)):
		var exp_out: SteamPublisherService.StartOutcome = svc.start_export_build(
			platform_key,
			bool(opts.get("align_preset", false)),
			preset_override
		)
		for line: String in exp_out.immediate_logs:
			print("[SteamCLI] " + line)
		if not exp_out.error_message.is_empty():
			printerr("[SteamCLI] " + exp_out.error_message)
			return 1
		var exp_rc: int = _wait_service_task(svc)
		if exp_rc != 0:
			return exp_rc

	if bool(opts.get("export_only", false)):
		return 0

	var req := SteamPublishRequest.new()
	req.platform_key = platform_key
	req.preset_name = preset_override
	req.steam_username = str(opts.get("user", OS.get_environment("STEAM_USER"))).strip_edges()
	req.target_branch = str(opts.get("branch", "")).strip_edges()
	req.build_description = str(opts.get("desc", "")).strip_edges()
	req.preview_only = bool(opts.get("preview", false))
	req.interactive_terminal = false
	req.open_web_after = false

	var up_out: SteamPublisherService.StartOutcome = svc.start_upload(req, str(opts.get("steamcmd", "")))
	for line: String in up_out.immediate_logs:
		print("[SteamCLI] " + line)
	if not up_out.error_message.is_empty():
		printerr("[SteamCLI] " + up_out.error_message)
		return 1
	return _wait_service_task(svc)


func _wait_service_task(svc: SteamPublisherService) -> int:
	while true:
		var poll: SteamPublisherService.PollOutcome = svc.poll_task()
		for line: String in poll.lines:
			print(line)
		if poll.finished:
			for post: String in poll.post_logs:
				print("[SteamCLI] " + post)
			return poll.exit_code
		OS.delay_msec(80)
	return 1


static func _parse_args(args: PackedStringArray) -> Dictionary:
	var out: Dictionary = {}
	var i: int = 0
	while i < args.size():
		var tok: String = args[i]
		if tok == "-h" or tok == "--help":
			out["help"] = true
		elif tok == "--preview":
			out["preview"] = true
		elif tok == "--align-preset":
			out["align_preset"] = true
		elif tok == "--export":
			out["export"] = true
		elif tok == "--export-only":
			out["export"] = true
			out["export_only"] = true
		elif tok.begins_with("--") and tok.contains("="):
			var kv: PackedStringArray = tok.substr(2).split("=", true, 1)
			out[kv[0].replace("-", "_")] = kv[1]
		elif tok.begins_with("-") and i + 1 < args.size():
			var key: String = tok.trim_prefix("--").trim_prefix("-").replace("-", "_")
			if key == "p":
				key = "platform"
			elif key == "u":
				key = "user"
			elif key == "b":
				key = "branch"
			elif key == "d":
				key = "desc"
			out[key] = args[i + 1]
			i += 1
		i += 1
	return out


static func _normalize_platform(raw: String) -> String:
	var low: String = raw.strip_edges().to_lower()
	if low in ["windows", "win"]:
		return SteamPublishConfig.PLATFORM_WINDOWS
	if low in ["macos", "mac", "osx"]:
		return SteamPublishConfig.PLATFORM_MACOS
	if low in ["linux"]:
		return SteamPublishConfig.PLATFORM_LINUX
	return ""


static func _print_usage() -> void:
	print("Usage: godot --headless --path . -s res://addons/steam_publisher/cli/steam_upload_cli.gd -- [options]")
	print("  --platform=<windows|macos|linux>")
	print("  --edition=<demo|full_game|spacewar>")
	print("  --preset=<export_preset_name>")
	print("  --export / --export-only / --align-preset")
	print("  --user=<steam_account>")
	print("  --branch=<branch_name>")
	print("  --desc=<build_desc>")
	print("  --steamcmd=<path>")
	print("  --preview")
