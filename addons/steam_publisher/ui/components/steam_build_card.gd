@tool
class_name SteamBuildCard
extends PanelContainer

## 双栏工作台左栏：发行档位、原生导出预设选择、构建状态与一键导出卡

signal selection_changed
signal preset_selected(preset_name: String)
signal open_export_dialog_requested
signal reveal_dir_requested
signal export_requested

@onready var _sec_title: Label = get_node_or_null("%SectionTitle") as Label
@onready var _depot_label: Label = get_node_or_null("%DepotLabel") as Label
@onready var _edition_lbl: Label = get_node_or_null("%EditionLabel") as Label
@onready var _edition_opt: OptionButton = get_node_or_null("%EditionOption") as OptionButton
@onready var _preset_lbl: Label = get_node_or_null("%PresetLabel") as Label
@onready var _preset_opt: OptionButton = get_node_or_null("%PresetOption") as OptionButton
@onready var _open_export_btn: Button = get_node_or_null("%OpenExportButton") as Button
@onready var _mode_lbl: Label = get_node_or_null("%RunModeLabel") as Label
@onready var _mode_opt: OptionButton = get_node_or_null("%RunModeOption") as OptionButton
@onready var _status_lbl: Label = get_node_or_null("%StatusTitleLabel") as Label
@onready var _state_label: Label = get_node_or_null("%ArtifactStateLabel") as Label
@onready var _meta_label: Label = get_node_or_null("%ArtifactMetaLabel") as Label
@onready var _reveal_btn: Button = get_node_or_null("%RevealDirButton") as Button
@onready var _export_btn: Button = get_node_or_null("%ExportButton") as Button

var _updating: bool = false
var _busy: bool = false
var _has_valid_dir: bool = false
var _preset_values: PackedStringArray = PackedStringArray()


func _ready() -> void:
	apply_locale()
	apply_theme(SteamEditorTheme.editor_scale())
	if _edition_opt != null:
		_edition_opt.item_selected.connect(func(_idx: int) -> void: _on_selector_changed())
	if _mode_opt != null:
		_mode_opt.item_selected.connect(func(_idx: int) -> void: _on_selector_changed())
	if _preset_opt != null:
		_preset_opt.item_selected.connect(func(_idx: int) -> void: _on_preset_changed())
	if _open_export_btn != null:
		_open_export_btn.pressed.connect(func() -> void: open_export_dialog_requested.emit())
	if _reveal_btn != null:
		_reveal_btn.pressed.connect(func() -> void: reveal_dir_requested.emit())
	if _export_btn != null:
		_export_btn.pressed.connect(func() -> void: export_requested.emit())


func apply_theme(scale_factor: float) -> void:
	custom_minimum_size.x = SteamEditorTheme.scaled(360.0, scale_factor)
	SteamEditorTheme.apply_card_style(self, scale_factor)
	SteamEditorTheme.apply_section_label(_sec_title)
	SteamEditorTheme.apply_muted_label(_depot_label)
	SteamEditorTheme.apply_muted_label(_meta_label)
	SteamEditorTheme.bind_button_icon(_open_export_btn, &"ExternalLink")
	SteamEditorTheme.bind_button_icon(_reveal_btn, &"Folder")
	SteamEditorTheme.bind_button_icon(_export_btn, &"PlayScene")

	var col_w: int = SteamEditorTheme.scaled(76.0, scale_factor)
	for lbl: Label in [_edition_lbl, _preset_lbl, _mode_lbl, _status_lbl]:
		if lbl != null:
			lbl.custom_minimum_size.x = col_w
	var row_h: int = SteamEditorTheme.scaled(32.0, scale_factor)
	for opt: Control in [_edition_opt, _preset_opt, _mode_opt]:
		if opt != null:
			opt.custom_minimum_size.y = row_h
	var side_btn := Vector2(SteamEditorTheme.scaled(80.0, scale_factor), row_h)
	for btn: Button in [_open_export_btn, _reveal_btn]:
		if btn != null:
			btn.custom_minimum_size = side_btn
	if _export_btn != null:
		_export_btn.custom_minimum_size.y = SteamEditorTheme.scaled(34.0, scale_factor)


func apply_locale() -> void:
	_updating = true
	if _sec_title != null:
		_sec_title.text = SteamEditorI18n.t(&"sec.build_target")
	if _edition_lbl != null:
		_edition_lbl.text = SteamEditorI18n.t(&"lbl.edition")
	if _preset_lbl != null:
		_preset_lbl.text = SteamEditorI18n.t(&"lbl.preset")
	if _open_export_btn != null:
		_open_export_btn.text = SteamEditorI18n.t(&"btn.export_panel")
	if _mode_lbl != null:
		_mode_lbl.text = SteamEditorI18n.t(&"lbl.run_mode")
	if _status_lbl != null:
		_status_lbl.text = SteamEditorI18n.t(&"lbl.status")
	if _reveal_btn != null:
		_reveal_btn.text = SteamEditorI18n.t(&"btn.reveal")
	if _export_btn != null:
		_export_btn.text = SteamEditorI18n.t(&"btn.export")
	_populate_static_options()
	_updating = false


func set_busy(busy: bool) -> void:
	_busy = busy
	if _preset_opt != null:
		_preset_opt.disabled = busy or _preset_values.is_empty()
	for ctrl: BaseButton in [_edition_opt, _mode_opt, _open_export_btn, _export_btn]:
		if ctrl != null:
			ctrl.disabled = busy
	if _reveal_btn != null:
		_reveal_btn.disabled = busy or not _has_valid_dir


func selected_preset_name() -> String:
	if _preset_opt == null or _preset_opt.selected < 0 or _preset_opt.selected >= _preset_values.size():
		return ""
	return _preset_values[_preset_opt.selected]


func render_state(config: SteamPublishConfig, status: SteamBuildStatus) -> void:
	if config == null or status == null:
		return
	_populate_static_options()
	_updating = true
	if _edition_opt != null:
		_edition_opt.selected = clampi(int(config.active_edition), 0, 2)
	if _mode_opt != null:
		_mode_opt.selected = 1 if config.offline_mode else 0
	_populate_preset_options(status)
	_updating = false

	_has_valid_dir = status.has_export_path and not status.content_dir.is_empty()
	if _reveal_btn != null:
		_reveal_btn.disabled = _busy or not _has_valid_dir

	var depot_id: int = config.active_profile().get_depot_id(status.platform_key)
	if _depot_label != null:
		_depot_label.text = SteamEditorI18n.t(&"art.depot_fmt", [depot_id]) if depot_id > 0 else SteamEditorI18n.t(&"art.no_depot")

	if not status.preset_found:
		_set_build_labels(SteamEditorI18n.t(&"preset.none"), "export_presets.cfg", SteamEditorTheme.color_warning())
	elif not status.has_export_path:
		_set_build_labels(SteamEditorI18n.t(&"art.no_path"), "export_presets.cfg", SteamEditorTheme.color_warning())
	elif status.ready:
		var drm_tag: String = SteamEditorI18n.t(&"art.drm_tag") if status.has_drm_bind_section else ""
		_set_build_labels(
			SteamEditorI18n.t(&"art.ready"),
			"%s · %d files%s" % [status.formatted_size(), status.file_count, drm_tag],
			SteamEditorTheme.color_success()
		)
	else:
		var target_rel: String = status.display_dir.path_join(status.entry_path.get_file())
		_set_build_labels(SteamEditorI18n.t(&"art.missing"), target_rel, SteamEditorTheme.color_warning())


func write_selector_to_config(config: SteamPublishConfig) -> void:
	if config == null:
		return
	if _edition_opt != null:
		config.active_edition = clampi(_edition_opt.selected, 0, 2) as SteamEditionProfile.Edition
	if _mode_opt != null:
		config.offline_mode = (_mode_opt.selected == 1)


func _populate_static_options() -> void:
	if _edition_opt != null:
		var prev_ed: int = maxi(0, _edition_opt.selected)
		_edition_opt.clear()
		_edition_opt.add_item(SteamEditorI18n.t(&"ed.demo"), 0)
		_edition_opt.add_item(SteamEditorI18n.t(&"ed.full"), 1)
		_edition_opt.add_item(SteamEditorI18n.t(&"ed.spacewar"), 2)
		_edition_opt.selected = clampi(prev_ed, 0, 2)
	if _mode_opt != null:
		var prev_md: int = maxi(0, _mode_opt.selected)
		_mode_opt.clear()
		_mode_opt.add_item(SteamEditorI18n.t(&"mode.online"), 0)
		_mode_opt.add_item(SteamEditorI18n.t(&"mode.offline"), 1)
		_mode_opt.selected = clampi(prev_md, 0, 1)


func _populate_preset_options(status: SteamBuildStatus) -> void:
	if _preset_opt == null:
		return
	_preset_opt.clear()
	_preset_values = PackedStringArray()
	if status.available_presets.is_empty():
		_preset_opt.add_item(SteamEditorI18n.t(&"preset.none"), 0)
		_preset_opt.selected = 0
		_preset_opt.disabled = true
		return

	var sel_idx: int = 0
	for i: int in range(status.available_presets.size()):
		var pname: String = status.available_presets[i]
		_preset_values.append(pname)
		_preset_opt.add_item(pname, i)
		if pname == status.preset_name:
			sel_idx = i
	_preset_opt.selected = sel_idx
	_preset_opt.disabled = _busy


func _set_build_labels(state_txt: String, meta_txt: String, state_col: Color) -> void:
	if _state_label != null:
		_state_label.text = state_txt
		_state_label.add_theme_color_override("font_color", state_col)
	if _meta_label != null:
		_meta_label.text = meta_txt


func _on_selector_changed() -> void:
	if _updating:
		return
	selection_changed.emit()


func _on_preset_changed() -> void:
	if _updating:
		return
	preset_selected.emit(selected_preset_name())
