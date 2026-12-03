@tool
class_name SteamPublisherDialog
extends Window

## Steamworks 发布台主窗口薄装配壳，组织对称双栏工作台、低频参数抽屉与输出终端

signal config_updated(config: SteamPublishConfig)
signal open_export_dialog_requested

@onready var _bg_panel: PanelContainer = get_node_or_null("%BackgroundPanel") as PanelContainer
@onready var _title_bar_panel: PanelContainer = get_node_or_null("%TitleBarPanel") as PanelContainer
@onready var _title_safe_left: Control = get_node_or_null("%TitleSafeLeft") as Control
@onready var _window_title_lbl: Label = get_node_or_null("%WindowTitleLabel") as Label
@onready var _safe_margin: MarginContainer = get_node_or_null("%SafeMargin") as MarginContainer
@onready var _workbench_row: HBoxContainer = get_node_or_null("%WorkbenchRow") as HBoxContainer
@onready var _header_bar: SteamHeaderBar = get_node_or_null("%HeaderBar") as SteamHeaderBar
@onready var _build_card: SteamBuildCard = get_node_or_null("%BuildCard") as SteamBuildCard
@onready var _upload_form: SteamUploadForm = get_node_or_null("%UploadForm") as SteamUploadForm
@onready var _settings_drawer: SteamSettingsDrawer = get_node_or_null("%SettingsDrawer") as SteamSettingsDrawer
@onready var _terminal_panel: SteamTerminalPanel = get_node_or_null("%TerminalPanel") as SteamTerminalPanel
@onready var _poll_timer: Timer = get_node_or_null("%PollTimer") as Timer

var _service: SteamPublisherService = null
var _ed_scale: float = 1.0
var _spinner_step: int = 0
var _resolved_platform: String = ""
var _selected_preset: String = ""


func setup(service: SteamPublisherService) -> void:
	_service = service


func _ready() -> void:
	_ed_scale = SteamEditorTheme.editor_scale()
	close_requested.connect(hide)
	visibility_changed.connect(_on_visibility_changed)
	titlebar_changed.connect(sync_chrome_post_popup)
	if _title_bar_panel != null:
		_title_bar_panel.gui_input.connect(_on_title_bar_gui_input)
	apply_locale()
	apply_editor_theme()
	_wire_signals()
	_bootstrap_initial_state()


func _exit_tree() -> void:
	if _service != null:
		_service.shutdown()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.is_pressed() and (event as InputEventKey).keycode == KEY_ESCAPE:
		set_input_as_handled()
		hide()


func sync_chrome_post_popup() -> void:
	SteamEditorTheme.sync_window_chrome(self, _title_bar_panel, _title_safe_left, _ed_scale)


func set_settings_open(open: bool) -> void:
	if _settings_drawer != null:
		_settings_drawer.visible = open
	if _header_bar != null:
		_header_bar.set_settings_expanded(open)


func apply_locale() -> void:
	var win_title: String = SteamEditorI18n.t(&"window.title")
	title = win_title
	if _window_title_lbl != null:
		_window_title_lbl.text = win_title
	if _header_bar != null:
		_header_bar.apply_locale()
	if _build_card != null:
		_build_card.apply_locale()
	if _upload_form != null:
		_upload_form.apply_locale()
	if _settings_drawer != null:
		_settings_drawer.apply_locale()
	if _terminal_panel != null:
		_terminal_panel.apply_locale()


func apply_editor_theme() -> void:
	_ed_scale = SteamEditorTheme.editor_scale()
	size = Vector2i(SteamEditorTheme.scaled(1040.0, _ed_scale), SteamEditorTheme.scaled(760.0, _ed_scale))
	min_size = Vector2i(SteamEditorTheme.scaled(900.0, _ed_scale), SteamEditorTheme.scaled(680.0, _ed_scale))
	SteamEditorTheme.apply_window_background(_bg_panel)
	sync_chrome_post_popup()
	if _window_title_lbl != null:
		_window_title_lbl.add_theme_color_override("font_color", SteamEditorTheme.color_font())
	if _safe_margin != null:
		_safe_margin.add_theme_constant_override("margin_left", SteamEditorTheme.scaled(14.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_top", SteamEditorTheme.scaled(8.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_right", SteamEditorTheme.scaled(14.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_bottom", SteamEditorTheme.scaled(12.0, _ed_scale))
	if _workbench_row != null:
		_workbench_row.add_theme_constant_override("separation", SteamEditorTheme.scaled(10.0, _ed_scale))
	if _header_bar != null:
		_header_bar.apply_theme(_ed_scale)
	if _build_card != null:
		_build_card.apply_theme(_ed_scale)
	if _upload_form != null:
		_upload_form.apply_theme(_ed_scale)
	if _settings_drawer != null:
		_settings_drawer.apply_theme(_ed_scale)
	if _terminal_panel != null:
		_terminal_panel.apply_theme(_ed_scale)


func refresh_status() -> void:
	var svc: SteamPublisherService = _ensure_service()
	var cfg: SteamPublishConfig = svc.config()
	var cmd_override: String = _settings_drawer.custom_steamcmd_path() if _settings_drawer != null else ""
	var status: SteamBuildStatus = svc.inspect_platform(_resolved_platform, cmd_override, _selected_preset)
	_resolved_platform = status.platform_key
	if not status.preset_name.is_empty():
		_selected_preset = status.preset_name
	if _header_bar != null:
		if svc.is_busy():
			_header_bar.render_running(svc.active_task_title(), _spinner_step)
		else:
			_header_bar.render_config(cfg)
	if _build_card != null:
		_build_card.render_state(cfg, status)
	if _upload_form != null:
		_upload_form.render_steamcmd_ready(status.steamcmd_ready)
	if _settings_drawer != null:
		_settings_drawer.sync_resolved_steamcmd(status.steamcmd_path)
		_settings_drawer.render_state(cfg, status)
	config_updated.emit(cfg)


func _on_visibility_changed() -> void:
	if visible:
		apply_editor_theme()


func _on_title_bar_gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed:
		return
	if mb.double_click:
		mode = Window.MODE_WINDOWED if mode == Window.MODE_MAXIMIZED else Window.MODE_MAXIMIZED
		return
	var win_id: int = get_window_id()
	if win_id != DisplayServer.INVALID_WINDOW_ID and DisplayServer.has_feature(DisplayServer.FEATURE_WINDOW_DRAG):
		DisplayServer.window_start_drag(win_id)


func _ensure_service() -> SteamPublisherService:
	if _service == null:
		_service = SteamPublisherService.new()
	return _service


func _bootstrap_initial_state() -> void:
	var svc: SteamPublisherService = _ensure_service()
	var cfg: SteamPublishConfig = svc.config()
	var default_plat: String = SteamPublishConfig.PLATFORM_MACOS if OS.get_name() == "macOS" else SteamPublishConfig.PLATFORM_WINDOWS
	_resolved_platform = SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_LAST_PLATFORM, default_plat)
	_selected_preset = SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_LAST_PRESET, "")
	if _settings_drawer != null:
		_settings_drawer.populate_initial_cmd(SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_STEAMCMD_PATH, ""))
		if _header_bar != null:
			_header_bar.set_settings_expanded(_settings_drawer.visible)
	if _upload_form != null:
		_upload_form.description_provider = svc.generate_default_description
		_upload_form.populate_initial(
			SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_STEAM_USER, ""),
			SteamConfigStore.load_editor_pref(SteamConfigStore.SETTING_LAST_BRANCH, cfg.default_branch),
			svc.generate_default_description(),
			cfg.open_web_after_upload
		)
	refresh_status()


func _wire_signals() -> void:
	if _header_bar != null:
		_header_bar.settings_toggled.connect(set_settings_open)
		_header_bar.refresh_requested.connect(refresh_status)
		_header_bar.save_requested.connect(_on_save_pressed)
		_header_bar.portal_requested.connect(func() -> void: OS.shell_open(_ensure_service().partner_builds_url()))
		_header_bar.stop_requested.connect(func() -> void: _ensure_service().stop_task())
	if _build_card != null:
		_build_card.selection_changed.connect(_on_selection_changed)
		_build_card.preset_selected.connect(_on_preset_selected)
		_build_card.open_export_dialog_requested.connect(func() -> void: open_export_dialog_requested.emit())
		_build_card.reveal_dir_requested.connect(_on_reveal_dir)
		_build_card.export_requested.connect(_on_export_requested)
	if _upload_form != null:
		_upload_form.upload_requested.connect(_on_upload_requested)
	if _settings_drawer != null:
		_settings_drawer.install_cmd_requested.connect(func() -> void: _handle_start_outcome(_ensure_service().start_install_steamcmd()))
		_settings_drawer.cmd_path_changed.connect(refresh_status)
		_settings_drawer.profile_edited.connect(_on_profile_edited)
		_settings_drawer.security_changed.connect(_on_security_changed)
	if _poll_timer != null:
		_poll_timer.timeout.connect(_on_poll_timer)


func _on_selection_changed() -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _build_card != null:
		_build_card.write_selector_to_config(svc.config())
	var bound_preset: String = svc.config().active_profile().get_preset_name(_resolved_platform)
	if not bound_preset.is_empty():
		_selected_preset = bound_preset
	var logs: PackedStringArray = svc.save_and_sync()
	if _terminal_panel != null and not logs.is_empty():
		_terminal_panel.append_lines(logs, SteamEditorTheme.color_success())
	refresh_status()


func _on_preset_selected(preset_name: String) -> void:
	var svc: SteamPublisherService = _ensure_service()
	_selected_preset = preset_name
	var cmd_override: String = _settings_drawer.custom_steamcmd_path() if _settings_drawer != null else ""
	var status: SteamBuildStatus = svc.inspect_platform(_resolved_platform, cmd_override, _selected_preset)
	_resolved_platform = status.platform_key
	svc.config().active_profile().set_preset_name(_resolved_platform, _selected_preset)
	SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_LAST_PLATFORM, _resolved_platform)
	SteamConfigStore.save_editor_pref(SteamConfigStore.SETTING_LAST_PRESET, _selected_preset)
	svc.save_and_sync(cmd_override)
	refresh_status()


func _on_profile_edited() -> void:
	var svc: SteamPublisherService = _ensure_service()
	var cfg: SteamPublishConfig = svc.config()
	if _settings_drawer != null:
		_settings_drawer.write_fields_to_config(cfg)
	if _header_bar != null:
		_header_bar.render_config(cfg)
	var cmd_override: String = _settings_drawer.custom_steamcmd_path() if _settings_drawer != null else ""
	if _build_card != null:
		_build_card.render_state(cfg, svc.inspect_platform(_resolved_platform, cmd_override, _selected_preset))


func _on_security_changed() -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _settings_drawer != null:
		_settings_drawer.write_fields_to_config(svc.config())
	svc.save_and_sync(_settings_drawer.custom_steamcmd_path() if _settings_drawer != null else "")
	refresh_status()


func _on_save_pressed() -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _settings_drawer != null:
		_settings_drawer.write_fields_to_config(svc.config())
	if not _selected_preset.is_empty():
		svc.config().active_profile().set_preset_name(_resolved_platform, _selected_preset)
	var logs: PackedStringArray = svc.save_and_sync(_settings_drawer.custom_steamcmd_path() if _settings_drawer != null else "")
	if _terminal_panel != null:
		_terminal_panel.append_lines(logs, SteamEditorTheme.color_success())
	refresh_status()


func _on_reveal_dir() -> void:
	var dir_path: String = _ensure_service().resolve_content_dir(_resolved_platform, _selected_preset)
	if dir_path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(dir_path)
	OS.shell_show_in_file_manager(dir_path)


func _on_export_requested() -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _settings_drawer != null:
		_settings_drawer.write_fields_to_config(svc.config())
	_handle_start_outcome(svc.start_export_build(_resolved_platform, false, _selected_preset))


func _on_upload_requested(interactive_terminal: bool) -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _settings_drawer != null:
		_settings_drawer.write_fields_to_config(svc.config())
	if _upload_form == null:
		return
	var req: SteamPublishRequest = _upload_form.collect_request(_resolved_platform, _selected_preset, interactive_terminal)
	svc.config().open_web_after_upload = req.open_web_after
	var cmd_override: String = _settings_drawer.custom_steamcmd_path() if _settings_drawer != null else ""
	_handle_start_outcome(svc.start_upload(req, cmd_override))


func _handle_start_outcome(outcome: SteamPublisherService.StartOutcome) -> void:
	if _terminal_panel != null and not outcome.immediate_logs.is_empty():
		_terminal_panel.append_lines(outcome.immediate_logs, SteamEditorTheme.color_success())
	if not outcome.error_message.is_empty():
		if _terminal_panel != null:
			_terminal_panel.append_error(outcome.error_message)
		return
	if outcome.launched_external or not outcome.started:
		refresh_status()
		return
	_spinner_step = 0
	if _terminal_panel != null:
		_terminal_panel.append_info(SteamEditorI18n.t(&"log.started_fmt", [outcome.task_title]))
	_set_busy_ui(true)
	if _poll_timer != null:
		_poll_timer.start()


func _on_poll_timer() -> void:
	var svc: SteamPublisherService = _ensure_service()
	_spinner_step = (_spinner_step + 1) % 8
	if _terminal_panel != null:
		_terminal_panel.tick_progress()
	if _header_bar != null and svc.is_busy():
		_header_bar.tick_spinner(_spinner_step)
	var poll: SteamPublisherService.PollOutcome = svc.poll_task()
	if _terminal_panel != null and not poll.lines.is_empty():
		_terminal_panel.append_lines(poll.lines)
	if not poll.finished:
		return
	if _poll_timer != null:
		_poll_timer.stop()
	_set_busy_ui(false)
	if _terminal_panel != null:
		if not poll.post_logs.is_empty():
			_terminal_panel.append_lines(poll.post_logs, SteamEditorTheme.color_success())
		if poll.exit_code == 0:
			_terminal_panel.append_line(SteamEditorI18n.t(&"log.done_fmt", [poll.task_title]), SteamEditorTheme.color_success())
		else:
			_terminal_panel.append_error(SteamEditorI18n.t(&"log.failed_fmt", [poll.exit_code, poll.task_title]))
	refresh_status()


func _set_busy_ui(busy: bool) -> void:
	var svc: SteamPublisherService = _ensure_service()
	if _header_bar != null:
		_header_bar.set_busy(busy)
		if busy:
			_header_bar.render_running(svc.active_task_title(), _spinner_step)
	if _build_card != null:
		_build_card.set_busy(busy)
	if _upload_form != null:
		_upload_form.set_busy(busy)
	if _settings_drawer != null:
		_settings_drawer.set_busy(busy)
	if _terminal_panel != null:
		_terminal_panel.set_busy(busy)
