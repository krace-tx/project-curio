@tool
class_name EnvSyncDialog
extends Window

## 环境同步主窗口装配壳，负责编排四个声明式子视图与 EnvSyncService 门面

signal status_refreshed(report: EnvSyncReport)

@onready var _bg_panel: PanelContainer = get_node_or_null("%BackgroundPanel") as PanelContainer
@onready var _safe_margin: MarginContainer = get_node_or_null("%SafeMargin") as MarginContainer
@onready var _header_bar: EnvHeaderBar = get_node_or_null("%HeaderBar") as EnvHeaderBar
@onready var _paths_panel: EnvPathsPanel = get_node_or_null("%PathsPanel") as EnvPathsPanel
@onready var _tree_panel: EnvComponentTree = get_node_or_null("%ComponentTreePanel") as EnvComponentTree
@onready var _terminal_panel: EnvTerminalPanel = get_node_or_null("%TerminalPanel") as EnvTerminalPanel
@onready var _poll_timer: Timer = get_node_or_null("%PollTimer") as Timer
@onready var _shield_key_dialog: EnvShieldKeyDialog = get_node_or_null("%ShieldKeyDialog") as EnvShieldKeyDialog

var _service: EnvSyncService = null
var _ed_scale: float = 1.0
var _spinner_step: int = 0
var _pending_shield_item: EnvSyncReport.ComponentItem = null


func setup(service: EnvSyncService) -> void:
	_service = service


func _ready() -> void:
	_ed_scale = EnvEditorTheme.editor_scale()
	close_requested.connect(hide)
	_apply_theme()
	_wire_signals()
	refresh_all(false)


func _exit_tree() -> void:
	if _service != null:
		_service.shutdown()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.is_pressed() and (event as InputEventKey).keycode == KEY_ESCAPE:
		set_input_as_handled()
		hide()


func refresh_all(allow_remote: bool, reset_scroll: bool = false) -> EnvSyncReport:
	var svc: EnvSyncService = _ensure_service()
	var user_paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	var report: EnvSyncReport = svc.inspect(user_paths, allow_remote)

	if _paths_panel != null:
		_paths_panel.fill_missing(report.paths)
		_paths_panel.set_shield_key_ready(EnvShieldKeyService.is_valid_key_file(report.paths.resolved_shield_key_path()))
	_render_current_state(report, reset_scroll)
	status_refreshed.emit(report)
	return report


func _ensure_service() -> EnvSyncService:
	if _service == null:
		_service = EnvSyncService.new()
	return _service


func _apply_theme() -> void:
	size = Vector2i(EnvEditorTheme.scaled(1080.0, _ed_scale), EnvEditorTheme.scaled(740.0, _ed_scale))
	min_size = Vector2i(EnvEditorTheme.scaled(900.0, _ed_scale), EnvEditorTheme.scaled(580.0, _ed_scale))
	EnvEditorTheme.apply_editor_panel_style(_bg_panel)
	if _safe_margin != null:
		_safe_margin.add_theme_constant_override("margin_left", EnvEditorTheme.scaled(20.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_top", EnvEditorTheme.scaled(16.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_right", EnvEditorTheme.scaled(20.0, _ed_scale))
		_safe_margin.add_theme_constant_override("margin_bottom", EnvEditorTheme.scaled(14.0, _ed_scale))
	if _header_bar != null:
		_header_bar.apply_theme(_ed_scale)
	if _paths_panel != null:
		_paths_panel.apply_theme(_ed_scale)
	if _tree_panel != null:
		_tree_panel.apply_theme(_ed_scale)
	if _terminal_panel != null:
		_terminal_panel.apply_theme(_ed_scale)
	if _shield_key_dialog != null:
		_shield_key_dialog.apply_theme(_ed_scale)


func _wire_signals() -> void:
	if _header_bar != null:
		_header_bar.refresh_requested.connect(func() -> void: refresh_all(true))
		_header_bar.save_requested.connect(_on_save_requested)
		_header_bar.align_all_requested.connect(_on_align_all_requested)
		_header_bar.stop_requested.connect(func() -> void: _ensure_service().stop_task())
	if _paths_panel != null:
		_paths_panel.paths_changed.connect(func(_p: EnvSyncPaths) -> void: refresh_all(false))
		_paths_panel.shield_key_setup_requested.connect(func() -> void:
			_pending_shield_item = null
			_open_shield_key_dialog(EnvShieldKeyDialog.FormMode.IMPORT)
		)
	if _tree_panel != null:
		_tree_panel.action_requested.connect(_on_item_action_requested)
	if _shield_key_dialog != null:
		_shield_key_dialog.key_imported.connect(_on_shield_key_imported)
		_shield_key_dialog.generate_requested.connect(_on_shield_key_generate_requested)
	if _poll_timer != null:
		_poll_timer.timeout.connect(_on_poll_timer)


func _render_current_state(report: EnvSyncReport, reset_scroll: bool) -> void:
	var svc: EnvSyncService = _ensure_service()
	if _header_bar != null:
		if svc.is_busy():
			_header_bar.render_running(svc.active_task_title(), _spinner_step)
		else:
			_header_bar.render_report(report)
	if _tree_panel != null:
		_tree_panel.render_report(report, svc.is_busy(), svc.active_item_id(), _spinner_step, reset_scroll)


func _on_save_requested() -> void:
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	var logs: PackedStringArray = _ensure_service().save_settings(paths)
	if _terminal_panel != null:
		_terminal_panel.append_lines(logs, EnvEditorTheme.COLOR_LOG_SUCCESS)
	refresh_all(false)


func _on_align_all_requested() -> void:
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	_handle_start_outcome(_ensure_service().start_align_all(paths), true)


func _on_item_action_requested(item: EnvSyncReport.ComponentItem) -> void:
	if item == null:
		return
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	if item.action == EnvSyncReport.Action.SETUP_SHIELD_KEY:
		_pending_shield_item = null
		_open_shield_key_dialog(EnvShieldKeyDialog.FormMode.IMPORT)
		return
	if EnvCommandBuilder.is_shield_build_action(item.action) and not EnvShieldKeyService.is_valid_key_file(paths.resolved_shield_key_path()):
		_pending_shield_item = item
		if _terminal_panel != null:
			_terminal_panel.append_warning("[Key] Master key missing, open setup form")
		_open_shield_key_dialog(EnvShieldKeyDialog.FormMode.IMPORT)
		return
	_handle_start_outcome(_ensure_service().start_item_action(item, paths), false)


func _open_shield_key_dialog(mode: EnvShieldKeyDialog.FormMode) -> void:
	if _shield_key_dialog == null or _ensure_service().is_busy():
		return
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	_shield_key_dialog.open_for_path(paths.resolved_shield_key_path(), mode)


func _on_shield_key_imported(key_path: String) -> void:
	if _paths_panel != null:
		_paths_panel.set_shield_key_path(key_path)
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	var logs: PackedStringArray = _ensure_service().save_settings(paths)
	if _terminal_panel != null:
		_terminal_panel.append_success("[Key] Imported Shield key -> " + key_path)
		_terminal_panel.append_lines(logs, EnvEditorTheme.COLOR_LOG_SUCCESS)
	refresh_all(false)
	_resume_pending_shield_item()


func _on_shield_key_generate_requested(key_path: String) -> void:
	if _paths_panel != null:
		_paths_panel.set_shield_key_path(key_path)
	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	_handle_start_outcome(_ensure_service().start_shield_keygen(key_path, paths), false)


func _resume_pending_shield_item() -> void:
	if _pending_shield_item == null:
		return
	var next_item: EnvSyncReport.ComponentItem = _pending_shield_item
	_pending_shield_item = null
	_on_item_action_requested(next_item)


func _handle_start_outcome(outcome: EnvSyncService.StartOutcome, is_align_all: bool) -> void:
	if _terminal_panel != null and not outcome.immediate_logs.is_empty():
		_terminal_panel.append_lines(outcome.immediate_logs, EnvEditorTheme.COLOR_LOG_SUCCESS)
	if not outcome.skip_message.is_empty():
		if _terminal_panel != null:
			if is_align_all:
				_terminal_panel.append_success(outcome.skip_message)
			else:
				_terminal_panel.append_warning(outcome.skip_message)
		refresh_all(false)
		return
	if not outcome.error_message.is_empty():
		if _terminal_panel != null:
			_terminal_panel.append_error(outcome.error_message)
		return
	if not outcome.started:
		if not outcome.immediate_logs.is_empty():
			refresh_all(false)
		return

	_spinner_step = 0
	if _terminal_panel != null:
		_terminal_panel.append_info("▶ Starting: " + outcome.task_title)
	_apply_busy_ui(true)
	if _poll_timer != null:
		_poll_timer.start()


func _on_poll_timer() -> void:
	var svc: EnvSyncService = _ensure_service()
	_spinner_step = (_spinner_step + 1) % 8
	if _terminal_panel != null:
		_terminal_panel.tick_progress()
	if _header_bar != null and svc.is_busy():
		_header_bar.tick_spinner(_spinner_step)
	if _tree_panel != null:
		_tree_panel.tick_spinner(svc.active_item_id(), _spinner_step)

	var paths: EnvSyncPaths = _paths_panel.collect_paths() if _paths_panel != null else EnvSyncPaths.new()
	var outcome: EnvSyncService.PollOutcome = svc.poll_task(paths)
	if _terminal_panel != null and not outcome.lines.is_empty():
		_terminal_panel.append_lines(outcome.lines)
	if not outcome.finished:
		return

	if _poll_timer != null:
		_poll_timer.stop()
	_apply_busy_ui(false)
	if _terminal_panel != null:
		if not outcome.post_logs.is_empty():
			_terminal_panel.append_lines(outcome.post_logs, EnvEditorTheme.COLOR_LOG_SUCCESS)
		if outcome.exit_code == 0:
			_terminal_panel.append_line("✔ Completed: " + outcome.task_title, EnvEditorTheme.COLOR_READY)
		else:
			_terminal_panel.append_error("✖ Failed (%d): %s" % [outcome.exit_code, outcome.task_title])
	refresh_all(false)
	if outcome.exit_code == 0 and outcome.task_title == "Generate Shield Key":
		_resume_pending_shield_item()
	else:
		_pending_shield_item = null


func _apply_busy_ui(busy: bool) -> void:
	var svc: EnvSyncService = _ensure_service()
	if _header_bar != null:
		_header_bar.set_busy(busy)
		if busy:
			_header_bar.render_running(svc.active_task_title(), _spinner_step)
		elif svc.last_report() != null:
			_header_bar.render_report(svc.last_report())
	if _terminal_panel != null:
		_terminal_panel.set_busy(busy)
	if _tree_panel != null:
		_tree_panel.set_busy_state(busy, svc.active_item_id(), _spinner_step)
