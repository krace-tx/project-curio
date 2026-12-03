@tool
class_name SteamEditorTheme
extends RefCounted

## 动态采样 Godot 4.7 Modern EditorTheme 中性色阶与原生控件样式

const _FALLBACK_BACKGROUND: Color = Color(0.080, 0.080, 0.080, 1.0)
const _FALLBACK_BASE: Color = Color(0.161, 0.161, 0.161, 1.0)
const _FALLBACK_INSET: Color = Color(0.118, 0.118, 0.118, 1.0)
const _FALLBACK_FONT: Color = Color(0.750, 0.750, 0.750, 1.0)
const _FALLBACK_SECTION: Color = Color(0.662, 0.662, 0.662, 1.0)
const _FALLBACK_MUTED: Color = Color(0.500, 0.500, 0.500, 1.0)
const _FALLBACK_ACCENT: Color = Color(0.337, 0.620, 1.0, 1.0)
const _FALLBACK_SUCCESS: Color = Color(0.450, 0.950, 0.500, 1.0)
const _FALLBACK_WARNING: Color = Color(0.830, 0.780, 0.620, 1.0)
const _FALLBACK_ERROR: Color = Color(1.0, 0.470, 0.420, 1.0)


static func editor_theme() -> Theme:
	if Engine.is_editor_hint() and EditorInterface.has_method("get_editor_theme"):
		var th: Theme = EditorInterface.get_editor_theme()
		if th != null:
			return th
	return null


static func editor_scale() -> float:
	if Engine.is_editor_hint():
		return maxf(1.0, EditorInterface.get_editor_scale())
	return 1.0


static func scaled(px: float, scale_factor: float) -> int:
	return roundi(px * scale_factor)


static func color_background() -> Color:
	return _editor_color(&"background", _FALLBACK_BACKGROUND)


static func color_base() -> Color:
	return _editor_color(&"base_color", _FALLBACK_BASE)


static func color_inset() -> Color:
	var th: Theme = editor_theme()
	if th != null and th.has_stylebox(&"normal", &"RichTextLabel"):
		var sb := th.get_stylebox(&"normal", &"RichTextLabel") as StyleBoxFlat
		if sb != null:
			return sb.bg_color
	return _editor_color(&"dark_color_1", _FALLBACK_INSET)


static func color_font() -> Color:
	return _editor_color(&"font_color", _FALLBACK_FONT)


static func color_section() -> Color:
	var th: Theme = editor_theme()
	if th != null and th.has_color(&"font_color", &"EditorInspectorSection"):
		return th.get_color(&"font_color", &"EditorInspectorSection")
	return _FALLBACK_SECTION


static func color_muted() -> Color:
	return _editor_color(&"font_readonly_color", _FALLBACK_MUTED)


static func color_accent() -> Color:
	return _editor_color(&"accent_color", _FALLBACK_ACCENT)


static func color_success() -> Color:
	return _editor_color(&"success_color", _FALLBACK_SUCCESS)


static func color_warning() -> Color:
	return _editor_color(&"warning_color", _FALLBACK_WARNING)


static func color_error() -> Color:
	return _editor_color(&"error_color", _FALLBACK_ERROR)


static func icon(icon_name: StringName) -> Texture2D:
	var th: Theme = editor_theme()
	if th != null and th.has_icon(icon_name, &"EditorIcons"):
		return th.get_icon(icon_name, &"EditorIcons")
	return null


static func spinner_icon_name(step: int) -> StringName:
	return StringName("Progress%d" % ((step % 8) + 1))


static func bind_button_icon(btn: Button, icon_name: StringName) -> void:
	if btn != null:
		btn.icon = icon(icon_name)


static func use_extended_titlebar(window: Window) -> bool:
	if window == null or window.is_embedded():
		return false
	return DisplayServer.has_feature(DisplayServer.FEATURE_EXTEND_TO_TITLE)


static func sync_window_chrome(
	window: Window,
	title_bar_panel: PanelContainer,
	title_safe_left: Control,
	scale_factor: float
) -> void:
	if window == null:
		return
	var th: Theme = editor_theme()
	if th != null:
		window.theme = th
	var extend_title: bool = use_extended_titlebar(window)
	if window.extend_to_title != extend_title:
		window.extend_to_title = extend_title
	if title_bar_panel != null:
		title_bar_panel.visible = extend_title
		var bar_sb := StyleBoxFlat.new()
		bar_sb.bg_color = color_background()
		bar_sb.content_margin_left = scaled(10.0, scale_factor)
		bar_sb.content_margin_right = scaled(14.0, scale_factor)
		bar_sb.content_margin_top = scaled(4.0, scale_factor)
		bar_sb.content_margin_bottom = scaled(2.0, scale_factor)
		title_bar_panel.add_theme_stylebox_override("panel", bar_sb)
		title_bar_panel.custom_minimum_size.y = scaled(30.0, scale_factor)
	if not extend_title:
		return
	var win_id: int = window.get_window_id()
	if win_id == DisplayServer.INVALID_WINDOW_ID:
		return
	var btn_ofs: int = scaled(14.0, scale_factor)
	DisplayServer.window_set_window_buttons_offset(Vector2i(btn_ofs, btn_ofs), win_id)
	var margins: Vector3i = DisplayServer.window_get_safe_title_margins(win_id)
	if title_safe_left != null:
		var safe_w: int = margins.x if margins.x > 0 else scaled(68.0, scale_factor)
		title_safe_left.custom_minimum_size.x = maxi(safe_w - scaled(6.0, scale_factor), scaled(58.0, scale_factor))


static func apply_window_background(panel: PanelContainer) -> void:
	if panel == null:
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = color_background()
	panel.add_theme_stylebox_override("panel", sb)


static func apply_card_style(panel: PanelContainer, scale_factor: float) -> void:
	if panel == null:
		return
	var sb := _make_surface_box(color_base(), scale_factor)
	sb.content_margin_left = scaled(12.0, scale_factor)
	sb.content_margin_right = scaled(12.0, scale_factor)
	sb.content_margin_top = scaled(8.0, scale_factor)
	sb.content_margin_bottom = scaled(10.0, scale_factor)
	panel.add_theme_stylebox_override("panel", sb)


static func apply_terminal_style(
	outer_panel: PanelContainer,
	header_panel: PanelContainer,
	log_box: RichTextLabel,
	scale_factor: float
) -> void:
	var radius: int = scaled(4.0, scale_factor)
	if outer_panel != null:
		var outer_sb := StyleBoxFlat.new()
		outer_sb.bg_color = color_inset()
		outer_sb.border_color = color_base().lightened(0.06)
		outer_sb.set_border_width_all(1)
		outer_sb.set_corner_radius_all(radius)
		outer_panel.add_theme_stylebox_override("panel", outer_sb)
	if header_panel != null:
		var head_sb := StyleBoxFlat.new()
		head_sb.bg_color = color_base()
		head_sb.border_color = color_background()
		head_sb.border_width_bottom = 1
		head_sb.corner_radius_top_left = radius
		head_sb.corner_radius_top_right = radius
		head_sb.content_margin_left = scaled(12.0, scale_factor)
		head_sb.content_margin_right = scaled(8.0, scale_factor)
		head_sb.content_margin_top = scaled(4.0, scale_factor)
		head_sb.content_margin_bottom = scaled(4.0, scale_factor)
		header_panel.add_theme_stylebox_override("panel", head_sb)
	if log_box != null:
		var log_sb := StyleBoxEmpty.new()
		log_sb.content_margin_left = scaled(12.0, scale_factor)
		log_sb.content_margin_right = scaled(12.0, scale_factor)
		log_sb.content_margin_top = scaled(8.0, scale_factor)
		log_sb.content_margin_bottom = scaled(8.0, scale_factor)
		log_box.add_theme_stylebox_override("normal", log_sb)


static func apply_section_label(label: Label) -> void:
	if label != null:
		label.add_theme_color_override("font_color", color_section())


static func apply_muted_label(label: Label) -> void:
	if label != null:
		label.add_theme_color_override("font_color", color_muted())


static func apply_output_font(label: RichTextLabel) -> void:
	if label == null:
		return
	var th: Theme = editor_theme()
	if th == null:
		return
	for font_name: StringName in [&"output_source", &"source"]:
		if th.has_font(font_name, &"EditorFonts"):
			label.add_theme_font_override("normal_font", th.get_font(font_name, &"EditorFonts"))
			break
	if th.has_font_size(&"output_source_size", &"EditorFonts"):
		label.add_theme_font_size_override(
			"normal_font_size",
			th.get_font_size(&"output_source_size", &"EditorFonts")
		)


static func make_badge_style(scale_factor: float) -> StyleBoxFlat:
	var sb := _make_surface_box(color_base(), scale_factor)
	sb.content_margin_left = scaled(10.0, scale_factor)
	sb.content_margin_right = scaled(10.0, scale_factor)
	sb.content_margin_top = scaled(5.0, scale_factor)
	sb.content_margin_bottom = scaled(5.0, scale_factor)
	return sb


static func apply_primary_button(btn: Button) -> void:
	if btn == null:
		return
	btn.theme_type_variation = &"PanelBackgroundButton"
	btn.add_theme_color_override("icon_normal_color", color_accent())
	btn.add_theme_color_override("icon_hover_color", color_accent().lightened(0.15))


static func apply_danger_button(btn: Button) -> void:
	if btn == null:
		return
	btn.add_theme_color_override("icon_normal_color", color_error())
	btn.add_theme_color_override("icon_hover_color", color_error().lightened(0.15))


static func _make_surface_box(bg: Color, scale_factor: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(scaled(4.0, scale_factor))
	var th: Theme = editor_theme()
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if es.has_setting("interface/theme/draw_extra_borders") and bool(es.get_setting("interface/theme/draw_extra_borders")):
			sb.set_border_width_all(maxi(1, roundi(scale_factor)))
			if th != null and th.has_color(&"extra_border_color_2", &"Editor"):
				sb.border_color = th.get_color(&"extra_border_color_2", &"Editor")
	return sb


static func _editor_color(color_name: StringName, fallback: Color) -> Color:
	var th: Theme = editor_theme()
	if th != null and th.has_color(color_name, &"Editor"):
		return th.get_color(color_name, &"Editor")
	return fallback
