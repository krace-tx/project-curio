@tool
class_name SteamHeaderBar
extends HBoxContainer

## 顶部状态徽章、参数抽屉开关与全局操作栏

signal settings_toggled(expanded: bool)
signal refresh_requested
signal save_requested
signal portal_requested
signal stop_requested

@onready var _status_badge: PanelContainer = get_node_or_null("%StatusBadge") as PanelContainer
@onready var _status_icon: TextureRect = get_node_or_null("%StatusIcon") as TextureRect
@onready var _prefix_label: Label = get_node_or_null("%PrefixLabel") as Label
@onready var _status_label: Label = get_node_or_null("%StatusLabel") as Label
@onready var _settings_btn: Button = get_node_or_null("%SettingsButton") as Button
@onready var _refresh_btn: Button = get_node_or_null("%RefreshButton") as Button
@onready var _save_btn: Button = get_node_or_null("%SaveButton") as Button
@onready var _portal_btn: Button = get_node_or_null("%PortalButton") as Button
@onready var _stop_btn: Button = get_node_or_null("%StopButton") as Button

var _ed_scale: float = 1.0


func _ready() -> void:
	if _settings_btn != null:
		_settings_btn.toggled.connect(func(on: bool) -> void: settings_toggled.emit(on))
	if _refresh_btn != null:
		_refresh_btn.pressed.connect(func() -> void: refresh_requested.emit())
	if _save_btn != null:
		_save_btn.pressed.connect(func() -> void: save_requested.emit())
	if _portal_btn != null:
		_portal_btn.pressed.connect(func() -> void: portal_requested.emit())
	if _stop_btn != null:
		_stop_btn.pressed.connect(func() -> void: stop_requested.emit())
	apply_locale()
	apply_theme(SteamEditorTheme.editor_scale())


func apply_theme(scale_factor: float) -> void:
	_ed_scale = scale_factor
	SteamEditorTheme.apply_muted_label(_prefix_label)
	SteamEditorTheme.bind_button_icon(_settings_btn, &"Tools")
	SteamEditorTheme.bind_button_icon(_refresh_btn, &"Reload")
	SteamEditorTheme.bind_button_icon(_save_btn, &"Save")
	SteamEditorTheme.bind_button_icon(_portal_btn, &"ExternalLink")
	SteamEditorTheme.bind_button_icon(_stop_btn, &"Stop")
	SteamEditorTheme.apply_danger_button(_stop_btn)
	if _status_badge != null:
		_status_badge.add_theme_stylebox_override("panel", SteamEditorTheme.make_badge_style(_ed_scale))
	var min_btn := Vector2(SteamEditorTheme.scaled(84.0, _ed_scale), SteamEditorTheme.scaled(32.0, _ed_scale))
	for btn: Button in [_settings_btn, _refresh_btn, _save_btn, _portal_btn, _stop_btn]:
		if btn != null:
			btn.custom_minimum_size = min_btn


func apply_locale() -> void:
	if _prefix_label != null:
		_prefix_label.text = SteamEditorI18n.t(&"badge.prefix")
	if _settings_btn != null:
		_settings_btn.text = SteamEditorI18n.t(&"btn.settings")
	if _refresh_btn != null:
		_refresh_btn.text = SteamEditorI18n.t(&"btn.refresh")
	if _save_btn != null:
		_save_btn.text = SteamEditorI18n.t(&"btn.save")
	if _portal_btn != null:
		_portal_btn.text = SteamEditorI18n.t(&"btn.portal")
	if _stop_btn != null:
		_stop_btn.text = SteamEditorI18n.t(&"btn.stop")


func set_settings_expanded(expanded: bool) -> void:
	if _settings_btn != null:
		_settings_btn.set_pressed_no_signal(expanded)


func set_busy(busy: bool) -> void:
	if _refresh_btn != null:
		_refresh_btn.disabled = busy
	if _save_btn != null:
		_save_btn.disabled = busy
	if _stop_btn != null:
		_stop_btn.visible = busy


func render_running(task_title: String, spinner_step: int) -> void:
	if _status_label == null:
		return
	_status_label.text = SteamEditorI18n.t(&"badge.running", [task_title])
	_apply_badge(SteamEditorTheme.color_accent(), SteamEditorTheme.spinner_icon_name(spinner_step))


func tick_spinner(spinner_step: int) -> void:
	if _status_icon != null:
		_status_icon.texture = SteamEditorTheme.icon(SteamEditorTheme.spinner_icon_name(spinner_step))


func render_config(config: SteamPublishConfig) -> void:
	if _status_label == null or config == null:
		return
	var app_id: int = config.active_app_id()
	if config.offline_mode:
		_status_label.text = SteamEditorI18n.t(&"badge.offline")
		_apply_badge(SteamEditorTheme.color_warning(), &"StatusWarning")
	elif config.active_edition == SteamEditionProfile.Edition.SPACEWAR:
		_status_label.text = SteamEditorI18n.t(&"badge.spacewar", [app_id])
		_apply_badge(SteamEditorTheme.color_warning(), &"StatusWarning")
	elif config.active_profile().app_id <= 0:
		_status_label.text = SteamEditorI18n.t(&"badge.unconfigured")
		_apply_badge(SteamEditorTheme.color_error(), &"StatusError")
	else:
		_status_label.text = SteamEditorI18n.t(&"badge.ready", [app_id])
		_apply_badge(SteamEditorTheme.color_success(), &"StatusSuccess")


func _apply_badge(accent: Color, icon_name: StringName) -> void:
	if _status_label != null:
		_status_label.add_theme_color_override("font_color", accent)
	if _status_icon != null:
		_status_icon.texture = SteamEditorTheme.icon(icon_name)
	if _status_badge != null:
		_status_badge.add_theme_stylebox_override("panel", SteamEditorTheme.make_badge_style(_ed_scale))
