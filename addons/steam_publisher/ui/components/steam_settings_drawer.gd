@tool
class_name SteamSettingsDrawer
extends PanelContainer

## 可折叠低频参数抽屉：SteamCMD 路径安装、档位 AppID/DepotID 与安全策略

signal install_cmd_requested
signal cmd_path_changed
signal profile_edited
signal security_changed

@onready var _sec_title: Label = get_node_or_null("%SectionTitle") as Label
@onready var _risk_label: Label = get_node_or_null("%PresetRiskLabel") as Label
@onready var _cmd_lbl: Label = get_node_or_null("%SteamCmdLabel") as Label
@onready var _steamcmd_edit: LineEdit = get_node_or_null("%SteamCmdEdit") as LineEdit
@onready var _browse_cmd_btn: Button = get_node_or_null("%BrowseCmdButton") as Button
@onready var _install_cmd_btn: Button = get_node_or_null("%InstallCmdButton") as Button
@onready var _profile_lbl: Label = get_node_or_null("%ProfileLabel") as Label
@onready var _app_name_edit: LineEdit = get_node_or_null("%AppNameEdit") as LineEdit
@onready var _app_id_lbl: Label = get_node_or_null("%AppIdLabel") as Label
@onready var _app_id_spin: SpinBox = get_node_or_null("%AppIdSpin") as SpinBox
@onready var _win_depot_lbl: Label = get_node_or_null("%WinDepotLabel") as Label
@onready var _win_depot_spin: SpinBox = get_node_or_null("%WinDepotSpin") as SpinBox
@onready var _mac_depot_lbl: Label = get_node_or_null("%MacDepotLabel") as Label
@onready var _mac_depot_spin: SpinBox = get_node_or_null("%MacDepotSpin") as SpinBox
@onready var _linux_depot_lbl: Label = get_node_or_null("%LinuxDepotLabel") as Label
@onready var _linux_depot_spin: SpinBox = get_node_or_null("%LinuxDepotSpin") as SpinBox
@onready var _security_lbl: Label = get_node_or_null("%SecurityTitleLabel") as Label
@onready var _shield_chk: CheckBox = get_node_or_null("%ShieldCheck") as CheckBox
@onready var _drm_wrap_chk: CheckBox = get_node_or_null("%DrmWrapCheck") as CheckBox
@onready var _drm_compat_chk: CheckBox = get_node_or_null("%DrmCompatCheck") as CheckBox
@onready var _cmd_picker: FileDialog = get_node_or_null("%CmdFileDialog") as FileDialog

var _updating: bool = false
var _is_spacewar: bool = true


func _ready() -> void:
	apply_locale()
	apply_theme(SteamEditorTheme.editor_scale())
	if _browse_cmd_btn != null:
		_browse_cmd_btn.pressed.connect(_on_browse_cmd)
	if _install_cmd_btn != null:
		_install_cmd_btn.pressed.connect(func() -> void: install_cmd_requested.emit())
	if _steamcmd_edit != null:
		_steamcmd_edit.text_changed.connect(func(_t: String) -> void: _on_cmd_text_changed())
	if _app_name_edit != null:
		_app_name_edit.text_changed.connect(func(_t: String) -> void: _emit_profile_edit())
	for spin: SpinBox in [_app_id_spin, _win_depot_spin, _mac_depot_spin, _linux_depot_spin]:
		if spin != null:
			spin.value_changed.connect(func(_v: float) -> void: _emit_profile_edit())
	for chk: CheckBox in [_shield_chk, _drm_wrap_chk, _drm_compat_chk]:
		if chk != null:
			chk.toggled.connect(func(_v: bool) -> void: _on_security_toggled())
	if _cmd_picker != null:
		_cmd_picker.file_selected.connect(_on_cmd_file_selected)


func apply_theme(scale_factor: float) -> void:
	SteamEditorTheme.apply_card_style(self, scale_factor)
	SteamEditorTheme.apply_section_label(_sec_title)
	if _risk_label != null:
		_risk_label.add_theme_color_override("font_color", SteamEditorTheme.color_warning())
	SteamEditorTheme.bind_button_icon(_browse_cmd_btn, &"Folder")
	SteamEditorTheme.bind_button_icon(_install_cmd_btn, &"AssetLib")
	var col_w: int = SteamEditorTheme.scaled(76.0, scale_factor)
	for lbl: Label in [_cmd_lbl, _profile_lbl, _security_lbl]:
		if lbl != null:
			lbl.custom_minimum_size.x = col_w
	var side_btn := Vector2(SteamEditorTheme.scaled(80.0, scale_factor), SteamEditorTheme.scaled(32.0, scale_factor))
	for btn: Button in [_browse_cmd_btn, _install_cmd_btn]:
		if btn != null:
			btn.custom_minimum_size = side_btn


func apply_locale() -> void:
	if _sec_title != null:
		_sec_title.text = SteamEditorI18n.t(&"sec.settings")
	if _cmd_lbl != null:
		_cmd_lbl.text = SteamEditorI18n.t(&"lbl.steamcmd")
	if _browse_cmd_btn != null:
		_browse_cmd_btn.text = SteamEditorI18n.t(&"btn.browse")
	if _install_cmd_btn != null:
		_install_cmd_btn.text = SteamEditorI18n.t(&"btn.install")
	if _profile_lbl != null:
		_profile_lbl.text = SteamEditorI18n.t(&"lbl.profile_params")
	if _app_id_lbl != null:
		_app_id_lbl.text = SteamEditorI18n.t(&"lbl.app_id_short")
	if _win_depot_lbl != null:
		_win_depot_lbl.text = SteamEditorI18n.t(&"lbl.win_short")
	if _mac_depot_lbl != null:
		_mac_depot_lbl.text = SteamEditorI18n.t(&"lbl.mac_short")
	if _linux_depot_lbl != null:
		_linux_depot_lbl.text = SteamEditorI18n.t(&"lbl.lin_short")
	if _security_lbl != null:
		_security_lbl.text = SteamEditorI18n.t(&"lbl.security")
	if _shield_chk != null:
		_shield_chk.text = SteamEditorI18n.t(&"chk.shield")
	if _drm_wrap_chk != null:
		_drm_wrap_chk.text = SteamEditorI18n.t(&"chk.drm_wrap")
	if _drm_compat_chk != null:
		_drm_compat_chk.text = SteamEditorI18n.t(&"chk.drm_compat")
	if _cmd_picker != null:
		_cmd_picker.title = SteamEditorI18n.t(&"dlg.pick_cmd")


func set_busy(busy: bool) -> void:
	for btn: BaseButton in [_browse_cmd_btn, _install_cmd_btn, _shield_chk, _drm_wrap_chk, _drm_compat_chk]:
		if btn != null:
			btn.disabled = busy
	for edit: LineEdit in [_steamcmd_edit, _app_name_edit]:
		if edit != null:
			edit.editable = not busy
	for spin: SpinBox in [_app_id_spin, _win_depot_spin, _mac_depot_spin, _linux_depot_spin]:
		if spin != null:
			spin.editable = not busy and not (_is_spacewar and spin == _app_id_spin)
	if not busy and _drm_compat_chk != null and _drm_wrap_chk != null:
		_drm_compat_chk.disabled = not _drm_wrap_chk.button_pressed


func populate_initial_cmd(steamcmd_path: String) -> void:
	if _steamcmd_edit != null and _steamcmd_edit.text.strip_edges().is_empty():
		_steamcmd_edit.text = steamcmd_path


func sync_resolved_steamcmd(resolved_path: String) -> void:
	if _steamcmd_edit != null and _steamcmd_edit.text.strip_edges().is_empty() and not resolved_path.is_empty():
		_updating = true
		_steamcmd_edit.text = resolved_path
		_updating = false


func custom_steamcmd_path() -> String:
	return _steamcmd_edit.text.strip_edges() if _steamcmd_edit != null else ""


func render_state(config: SteamPublishConfig, status: SteamBuildStatus) -> void:
	if config == null or status == null:
		return
	var prof: SteamEditionProfile = config.active_profile()
	_is_spacewar = (prof.edition == SteamEditionProfile.Edition.SPACEWAR)
	_updating = true
	if _app_name_edit != null:
		_app_name_edit.text = prof.app_name
	if _app_id_spin != null:
		_app_id_spin.value = prof.app_id
		_app_id_spin.editable = not _is_spacewar
	if _win_depot_spin != null:
		_win_depot_spin.value = prof.windows_depot_id
	if _mac_depot_spin != null:
		_mac_depot_spin.value = prof.macos_depot_id
	if _linux_depot_spin != null:
		_linux_depot_spin.value = prof.linux_depot_id
	if _shield_chk != null:
		_shield_chk.button_pressed = config.enable_shield_encryption
	if _drm_wrap_chk != null:
		_drm_wrap_chk.button_pressed = config.enable_windows_drm_wrap
	if _drm_compat_chk != null:
		_drm_compat_chk.button_pressed = (config.windows_drm_flags == SteamPublishConfig.DRM_FLAGS_COMPAT)
		_drm_compat_chk.disabled = not config.enable_windows_drm_wrap
	_updating = false

	if _risk_label != null:
		_risk_label.text = ("⚠ " + status.preset_warnings[0]) if not status.preset_warnings.is_empty() else ""


func write_fields_to_config(config: SteamPublishConfig) -> void:
	if config == null:
		return
	var prof: SteamEditionProfile = config.active_profile()
	if _app_name_edit != null and not _app_name_edit.text.strip_edges().is_empty():
		prof.app_name = _app_name_edit.text.strip_edges()
	if _app_id_spin != null and prof.edition != SteamEditionProfile.Edition.SPACEWAR:
		prof.app_id = roundi(_app_id_spin.value)
	if _win_depot_spin != null:
		prof.windows_depot_id = roundi(_win_depot_spin.value)
	if _mac_depot_spin != null:
		prof.macos_depot_id = roundi(_mac_depot_spin.value)
	if _linux_depot_spin != null:
		prof.linux_depot_id = roundi(_linux_depot_spin.value)
	if _shield_chk != null:
		config.enable_shield_encryption = _shield_chk.button_pressed
	if _drm_wrap_chk != null:
		config.enable_windows_drm_wrap = _drm_wrap_chk.button_pressed
	if _drm_compat_chk != null:
		config.windows_drm_flags = (
			SteamPublishConfig.DRM_FLAGS_COMPAT
			if _drm_compat_chk.button_pressed
			else SteamPublishConfig.DRM_FLAGS_NORMAL
		)
		_drm_compat_chk.disabled = not config.enable_windows_drm_wrap


func _on_browse_cmd() -> void:
	if _cmd_picker != null:
		_cmd_picker.popup_centered_ratio(0.55)


func _on_cmd_file_selected(path: String) -> void:
	if _steamcmd_edit != null:
		_steamcmd_edit.text = path
		cmd_path_changed.emit()


func _on_cmd_text_changed() -> void:
	if not _updating:
		cmd_path_changed.emit()


func _emit_profile_edit() -> void:
	if not _updating:
		profile_edited.emit()


func _on_security_toggled() -> void:
	if _updating:
		return
	if _drm_compat_chk != null and _drm_wrap_chk != null:
		_drm_compat_chk.disabled = not _drm_wrap_chk.button_pressed
	security_changed.emit()
