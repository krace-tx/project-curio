@tool
class_name SteamUploadForm
extends PanelContainer

## 双栏工作台右栏：账号、分支、版本说明与 SteamPipe 推送主操作卡

signal upload_requested(interactive_terminal: bool)

@onready var _sec_title: Label = get_node_or_null("%SectionTitle") as Label
@onready var _cmd_state_lbl: Label = get_node_or_null("%CmdStateLabel") as Label
@onready var _account_lbl: Label = get_node_or_null("%AccountLabel") as Label
@onready var _username_edit: LineEdit = get_node_or_null("%UsernameEdit") as LineEdit
@onready var _branch_lbl: Label = get_node_or_null("%BranchLabel") as Label
@onready var _branch_edit: LineEdit = get_node_or_null("%BranchEdit") as LineEdit
@onready var _branch_menu_btn: MenuButton = get_node_or_null("%BranchPresetButton") as MenuButton
@onready var _desc_lbl: Label = get_node_or_null("%DescLabel") as Label
@onready var _desc_edit: LineEdit = get_node_or_null("%DescEdit") as LineEdit
@onready var _refresh_desc_btn: Button = get_node_or_null("%RefreshDescButton") as Button
@onready var _options_lbl: Label = get_node_or_null("%OptionsLabel") as Label
@onready var _preview_chk: CheckBox = get_node_or_null("%PreviewCheck") as CheckBox
@onready var _open_web_chk: CheckBox = get_node_or_null("%OpenWebCheck") as CheckBox
@onready var _silent_btn: Button = get_node_or_null("%SilentUploadButton") as Button
@onready var _terminal_btn: Button = get_node_or_null("%TerminalUploadButton") as Button
@onready var _default_confirm: ConfirmationDialog = get_node_or_null("%DefaultBranchConfirm") as ConfirmationDialog

var description_provider: Callable = Callable()
var _pending_interactive: bool = true


func _ready() -> void:
	apply_locale()
	apply_theme(SteamEditorTheme.editor_scale())
	if _refresh_desc_btn != null:
		_refresh_desc_btn.pressed.connect(_on_refresh_desc_pressed)
	if _silent_btn != null:
		_silent_btn.pressed.connect(func() -> void: _request_upload(false))
	if _terminal_btn != null:
		_terminal_btn.pressed.connect(func() -> void: _request_upload(true))
	if _default_confirm != null:
		_default_confirm.confirmed.connect(func() -> void: upload_requested.emit(_pending_interactive))


func apply_theme(scale_factor: float) -> void:
	custom_minimum_size.x = SteamEditorTheme.scaled(360.0, scale_factor)
	SteamEditorTheme.apply_card_style(self, scale_factor)
	SteamEditorTheme.apply_section_label(_sec_title)
	SteamEditorTheme.bind_button_icon(_refresh_desc_btn, &"Reload")
	SteamEditorTheme.bind_button_icon(_silent_btn, &"MoveUp")
	SteamEditorTheme.bind_button_icon(_terminal_btn, &"Terminal")
	SteamEditorTheme.apply_primary_button(_terminal_btn)

	var col_w: int = SteamEditorTheme.scaled(76.0, scale_factor)
	for lbl: Label in [_account_lbl, _branch_lbl, _desc_lbl, _options_lbl]:
		if lbl != null:
			lbl.custom_minimum_size.x = col_w
	var row_h: int = SteamEditorTheme.scaled(32.0, scale_factor)
	for edit: Control in [_username_edit, _branch_edit, _desc_edit]:
		if edit != null:
			edit.custom_minimum_size.y = row_h
	var side_btn := Vector2(SteamEditorTheme.scaled(80.0, scale_factor), row_h)
	for btn: Control in [_branch_menu_btn, _refresh_desc_btn]:
		if btn != null:
			btn.custom_minimum_size = side_btn
	var act_h: int = SteamEditorTheme.scaled(34.0, scale_factor)
	for act_btn: Button in [_silent_btn, _terminal_btn]:
		if act_btn != null:
			act_btn.custom_minimum_size.y = act_h


func apply_locale() -> void:
	if _sec_title != null:
		_sec_title.text = SteamEditorI18n.t(&"sec.publish")
	if _account_lbl != null:
		_account_lbl.text = SteamEditorI18n.t(&"lbl.account")
	if _branch_lbl != null:
		_branch_lbl.text = SteamEditorI18n.t(&"lbl.branch")
	if _branch_menu_btn != null:
		_branch_menu_btn.text = SteamEditorI18n.t(&"btn.preset")
	if _desc_lbl != null:
		_desc_lbl.text = SteamEditorI18n.t(&"lbl.desc")
	if _refresh_desc_btn != null:
		_refresh_desc_btn.text = SteamEditorI18n.t(&"btn.regen")
	if _options_lbl != null:
		_options_lbl.text = SteamEditorI18n.t(&"lbl.options")
	if _preview_chk != null:
		_preview_chk.text = SteamEditorI18n.t(&"chk.preview")
	if _open_web_chk != null:
		_open_web_chk.text = SteamEditorI18n.t(&"chk.open_web")
	if _silent_btn != null:
		_silent_btn.text = SteamEditorI18n.t(&"btn.upload_silent")
	if _terminal_btn != null:
		_terminal_btn.text = SteamEditorI18n.t(&"btn.upload_term")
	if _default_confirm != null:
		_default_confirm.title = SteamEditorI18n.t(&"dlg.confirm_title")
		_default_confirm.dialog_text = SteamEditorI18n.t(&"dlg.confirm_text")
		_default_confirm.ok_button_text = SteamEditorI18n.t(&"dlg.confirm_ok")
		_default_confirm.cancel_button_text = SteamEditorI18n.t(&"dlg.confirm_cancel")
	_setup_branch_menu()


func set_busy(busy: bool) -> void:
	for btn: BaseButton in [
		_branch_menu_btn, _refresh_desc_btn, _preview_chk,
		_open_web_chk, _silent_btn, _terminal_btn,
	]:
		if btn != null:
			btn.disabled = busy
	for edit: LineEdit in [_username_edit, _branch_edit, _desc_edit]:
		if edit != null:
			edit.editable = not busy


func populate_initial(username: String, branch: String, default_desc: String, open_web: bool) -> void:
	if _username_edit != null and _username_edit.text.strip_edges().is_empty():
		_username_edit.text = username
	if _branch_edit != null and _branch_edit.text.strip_edges().is_empty():
		_branch_edit.text = branch
	if _desc_edit != null and _desc_edit.text.strip_edges().is_empty():
		_desc_edit.text = default_desc
	if _open_web_chk != null:
		_open_web_chk.button_pressed = open_web


func render_steamcmd_ready(ready: bool) -> void:
	if _cmd_state_lbl == null:
		return
	_cmd_state_lbl.text = SteamEditorI18n.t(&"cmd.ready" if ready else &"cmd.missing")
	_cmd_state_lbl.add_theme_color_override(
		"font_color",
		SteamEditorTheme.color_success() if ready else SteamEditorTheme.color_warning()
	)


func collect_request(platform_key: String, preset_name: String, interactive_terminal: bool) -> SteamPublishRequest:
	var req := SteamPublishRequest.new()
	req.platform_key = platform_key
	req.preset_name = preset_name
	req.steam_username = _username_edit.text.strip_edges() if _username_edit != null else ""
	req.target_branch = _branch_edit.text.strip_edges() if _branch_edit != null else ""
	req.build_description = _desc_edit.text.strip_edges() if _desc_edit != null else ""
	req.preview_only = _preview_chk.button_pressed if _preview_chk != null else false
	req.open_web_after = _open_web_chk.button_pressed if _open_web_chk != null else true
	req.interactive_terminal = interactive_terminal
	return req


func _on_refresh_desc_pressed() -> void:
	if description_provider.is_valid() and _desc_edit != null:
		_desc_edit.text = str(description_provider.call())


func _setup_branch_menu() -> void:
	if _branch_menu_btn == null:
		return
	var popup: PopupMenu = _branch_menu_btn.get_popup()
	popup.clear()
	popup.add_item(SteamEditorI18n.t(&"branch.none"), 0)
	popup.add_separator()
	popup.add_item(SteamEditorI18n.t(&"branch.default"), 1)
	popup.add_item(SteamEditorI18n.t(&"branch.internal"), 2)
	popup.add_item(SteamEditorI18n.t(&"branch.beta"), 3)
	if not popup.id_pressed.is_connected(_on_branch_preset_selected):
		popup.id_pressed.connect(_on_branch_preset_selected)


func _on_branch_preset_selected(id: int) -> void:
	if _branch_edit == null:
		return
	match id:
		0:
			_branch_edit.text = ""
		1:
			_branch_edit.text = "default"
		2:
			_branch_edit.text = "internal_test"
		3:
			_branch_edit.text = "beta"


func _request_upload(interactive_terminal: bool) -> void:
	var branch: String = _branch_edit.text.strip_edges() if _branch_edit != null else ""
	var is_preview: bool = _preview_chk.button_pressed if _preview_chk != null else false
	if branch == "default" and not is_preview and _default_confirm != null:
		_pending_interactive = interactive_terminal
		_default_confirm.popup_centered()
		return
	upload_requested.emit(interactive_terminal)
