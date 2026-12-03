@tool
class_name EnvEditorTheme
extends RefCounted

## 编辑器 DPI 缩放、内置图标、字体与语义色板工具

const COLOR_READY: Color = Color(0.52, 0.92, 0.64)
const COLOR_DRIFT: Color = Color(1.0, 0.82, 0.38)
const COLOR_ERROR: Color = Color(0.98, 0.50, 0.48)
const COLOR_RUNNING: Color = Color(0.44, 0.78, 1.0)
const COLOR_OPTIONAL: Color = Color(0.62, 0.68, 0.78)
const COLOR_LOG_DEFAULT: Color = Color(0.84, 0.88, 0.93)
const COLOR_LOG_SUCCESS: Color = Color(0.56, 0.90, 0.68)
const COLOR_LOG_INFO: Color = Color(0.46, 0.80, 1.0)
const COLOR_LOG_WARN: Color = Color(0.95, 0.76, 0.38)


static func editor_scale() -> float:
	if Engine.is_editor_hint():
		return maxf(1.0, EditorInterface.get_editor_scale())
	return 1.0


static func scaled(px: float, scale_factor: float) -> int:
	return roundi(px * scale_factor)


static func icon(icon_name: StringName) -> Texture2D:
	if Engine.is_editor_hint() and EditorInterface.get_base_control() != null:
		var base: Control = EditorInterface.get_base_control()
		if base.has_theme_icon(icon_name, &"EditorIcons"):
			return base.get_theme_icon(icon_name, &"EditorIcons")
	return null


static func spinner_icon_name(step: int) -> StringName:
	return StringName("Progress%d" % ((step % 8) + 1))


static func bind_button_icon(btn: Button, icon_name: StringName) -> void:
	if btn != null:
		btn.icon = icon(icon_name)


static func apply_editor_panel_style(panel: PanelContainer) -> void:
	if panel == null or not Engine.is_editor_hint() or EditorInterface.get_base_control() == null:
		return
	var base: Control = EditorInterface.get_base_control()
	if base.has_theme_stylebox(&"panel", &"EditorStyles"):
		panel.add_theme_stylebox_override("panel", base.get_theme_stylebox(&"panel", &"EditorStyles"))


static func apply_output_font(label: RichTextLabel) -> void:
	if label == null or not Engine.is_editor_hint() or EditorInterface.get_base_control() == null:
		return
	var base: Control = EditorInterface.get_base_control()
	for font_name: StringName in [&"output_source", &"source"]:
		if base.has_theme_font(font_name, &"EditorFonts"):
			label.add_theme_font_override("normal_font", base.get_theme_font(font_name, &"EditorFonts"))
			break
	if base.has_theme_font_size(&"output_source_size", &"EditorFonts"):
		label.add_theme_font_size_override("normal_font_size", base.get_theme_font_size(&"output_source_size", &"EditorFonts"))


static func make_badge_style(accent: Color, scale_factor: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.12)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.32)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(scaled(6.0, scale_factor))
	sb.content_margin_left = scaled(12.0, scale_factor)
	sb.content_margin_right = scaled(12.0, scale_factor)
	sb.content_margin_top = scaled(5.0, scale_factor)
	sb.content_margin_bottom = scaled(5.0, scale_factor)
	return sb
