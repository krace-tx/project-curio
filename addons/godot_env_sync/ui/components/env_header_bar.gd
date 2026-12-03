@tool
class_name EnvHeaderBar
extends HBoxContainer

## 顶部引擎状态徽章与全局操作工具栏视图

signal refresh_requested
signal save_requested
signal align_all_requested
signal stop_requested

@onready var _status_badge: PanelContainer = get_node_or_null("%StatusBadge") as PanelContainer
@onready var _status_icon: TextureRect = get_node_or_null("%StatusIcon") as TextureRect
@onready var _version_value: Label = get_node_or_null("%VersionValue") as Label
@onready var _refresh_btn: Button = get_node_or_null("%RefreshButton") as Button
@onready var _save_btn: Button = get_node_or_null("%SaveButton") as Button
@onready var _align_btn: Button = get_node_or_null("%AlignAllButton") as Button
@onready var _stop_btn: Button = get_node_or_null("%StopButton") as Button

var _ed_scale: float = 1.0


func _ready() -> void:
	if _refresh_btn != null:
		_refresh_btn.pressed.connect(func() -> void: refresh_requested.emit())
	if _save_btn != null:
		_save_btn.pressed.connect(func() -> void: save_requested.emit())
	if _align_btn != null:
		_align_btn.pressed.connect(func() -> void: align_all_requested.emit())
	if _stop_btn != null:
		_stop_btn.pressed.connect(func() -> void: stop_requested.emit())


func apply_theme(scale_factor: float) -> void:
	_ed_scale = scale_factor
	EnvEditorTheme.bind_button_icon(_refresh_btn, &"Reload")
	EnvEditorTheme.bind_button_icon(_save_btn, &"Save")
	EnvEditorTheme.bind_button_icon(_align_btn, &"Tools")
	EnvEditorTheme.bind_button_icon(_stop_btn, &"Stop")
	var btn_size := Vector2(EnvEditorTheme.scaled(88.0, _ed_scale), EnvEditorTheme.scaled(30.0, _ed_scale))
	for btn: Button in [_refresh_btn, _save_btn, _align_btn, _stop_btn]:
		if btn != null:
			btn.custom_minimum_size = btn_size


func set_busy(busy: bool) -> void:
	if _align_btn != null:
		_align_btn.disabled = busy
	if _refresh_btn != null:
		_refresh_btn.disabled = busy
	if _save_btn != null:
		_save_btn.disabled = busy
	if _stop_btn != null:
		_stop_btn.visible = busy


func render_running(task_title: String, spinner_step: int) -> void:
	if _version_value == null:
		return
	_version_value.text = "Running · %s" % task_title
	_apply_badge_tone(EnvEditorTheme.COLOR_RUNNING, EnvEditorTheme.spinner_icon_name(spinner_step))


func render_report(report: EnvSyncReport) -> void:
	if _version_value == null or report == null or report.contract == null:
		return
	var cur: String = report.contract.template_version
	if report.drift != null and report.drift.version_changed:
		_version_value.text = "%s → %s · Drift" % [report.drift.locked_version, cur]
		_apply_badge_tone(EnvEditorTheme.COLOR_DRIFT, &"StatusWarning")
	elif report.missing_count > 0:
		_version_value.text = "%s · %d Missing" % [cur, report.missing_count]
		_apply_badge_tone(EnvEditorTheme.COLOR_ERROR, &"StatusError")
	else:
		_version_value.text = "%s · Synced" % cur
		_apply_badge_tone(EnvEditorTheme.COLOR_READY, &"StatusSuccess")


func tick_spinner(spinner_step: int) -> void:
	if _status_icon != null:
		_status_icon.texture = EnvEditorTheme.icon(EnvEditorTheme.spinner_icon_name(spinner_step))


func _apply_badge_tone(accent: Color, icon_name: StringName) -> void:
	_version_value.add_theme_color_override("font_color", accent)
	if _status_icon != null:
		_status_icon.texture = EnvEditorTheme.icon(icon_name)
	if _status_badge != null:
		_status_badge.add_theme_stylebox_override("panel", EnvEditorTheme.make_badge_style(accent, _ed_scale))
