@tool
class_name EnvActionCellPainter
extends RefCounted

## 组件树 Action 列胶囊按钮与矢量下载图标绘制器


static func draw_action_cell(
	tree: Tree,
	rect: Rect2,
	comp: EnvSyncReport.ComponentItem,
	busy: bool,
	is_active: bool,
	is_hovered: bool,
	ed_scale: float,
	spinner_step: int
) -> void:
	if tree == null or comp == null or not comp.is_actionable():
		return

	var btn_w: float = minf(rect.size.x - EnvEditorTheme.scaled(16.0, ed_scale), float(EnvEditorTheme.scaled(94.0, ed_scale)))
	var btn_h: float = minf(rect.size.y - EnvEditorTheme.scaled(6.0, ed_scale), float(EnvEditorTheme.scaled(25.0, ed_scale)))
	var btn_rect := Rect2(
		rect.position.x + (rect.size.x - btn_w) * 0.5,
		rect.position.y + (rect.size.y - btn_h) * 0.5,
		btn_w,
		btn_h
	)

	var style: Dictionary = _resolve_visual_style(comp, busy, is_active, is_hovered, spinner_step)
	var bg_col: Color = style["bg"] as Color
	var border_col: Color = style["border"] as Color
	var txt_col: Color = style["text"] as Color
	var label_text: String = str(style["label"])
	var icon_tex: Texture2D = style["icon"] as Texture2D
	var use_vector_dl: bool = bool(style["vector_dl"])

	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = border_col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(EnvEditorTheme.scaled(5.0, ed_scale))
	tree.draw_style_box(sb, btn_rect)

	_draw_button_content(tree, btn_rect, label_text, txt_col, icon_tex, use_vector_dl, ed_scale)


static func _resolve_visual_style(
	comp: EnvSyncReport.ComponentItem,
	busy: bool,
	is_active: bool,
	is_hovered: bool,
	spinner_step: int
) -> Dictionary:
	var bg_col: Color
	var border_col: Color
	var txt_col: Color
	var label_text: String
	var icon_tex: Texture2D = null
	var use_vector_dl: bool = false

	if is_active:
		bg_col = Color(0.20, 0.48, 0.94, 0.36)
		border_col = Color(0.42, 0.74, 1.0, 0.80)
		txt_col = Color(0.95, 0.98, 1.0)
		label_text = "Running"
		icon_tex = EnvEditorTheme.icon(EnvEditorTheme.spinner_icon_name(spinner_step))
	elif comp.action == EnvSyncReport.Action.SETUP_SHIELD_KEY:
		if not comp.is_ready():
			bg_col = Color(0.22, 0.48, 0.94, 0.52 if is_hovered else 0.28)
			border_col = Color(0.45, 0.72, 1.0, 0.92 if is_hovered else 0.60)
			txt_col = Color(0.96, 0.98, 1.0)
			label_text = "Setup"
		else:
			bg_col = Color(1.0, 1.0, 1.0, 0.16 if is_hovered else 0.07)
			border_col = Color(1.0, 1.0, 1.0, 0.32 if is_hovered else 0.14)
			txt_col = Color(0.92, 0.95, 0.98)
			label_text = "Manage"
		icon_tex = EnvEditorTheme.icon(&"Key")
	elif not comp.is_ready():
		bg_col = Color(0.22, 0.48, 0.94, 0.52 if is_hovered else 0.28)
		border_col = Color(0.45, 0.72, 1.0, 0.92 if is_hovered else 0.60)
		txt_col = Color(0.96, 0.98, 1.0)
		label_text = "Install"
		use_vector_dl = true
	else:
		bg_col = Color(1.0, 1.0, 1.0, 0.16 if is_hovered else 0.07)
		border_col = Color(1.0, 1.0, 1.0, 0.32 if is_hovered else 0.14)
		txt_col = Color(0.92, 0.95, 0.98)
		label_text = "Sync"
		icon_tex = EnvEditorTheme.icon(&"Reload")

	if busy and not is_active:
		bg_col.a *= 0.42
		border_col.a *= 0.42
		txt_col.a *= 0.42

	return {
		"bg": bg_col,
		"border": border_col,
		"text": txt_col,
		"label": label_text,
		"icon": icon_tex,
		"vector_dl": use_vector_dl,
	}


static func _draw_button_content(
	tree: Tree,
	btn_rect: Rect2,
	label_text: String,
	txt_col: Color,
	icon_tex: Texture2D,
	use_vector_dl: bool,
	ed_scale: float
) -> void:
	var font: Font = tree.get_theme_font(&"font")
	var font_size: int = tree.get_theme_font_size(&"font_size")
	var tl := TextLine.new()
	tl.add_string(label_text, font, font_size)
	var tl_size: Vector2 = tl.get_size()

	var has_icon: bool = use_vector_dl or (icon_tex != null)
	var icon_sz: float = float(EnvEditorTheme.scaled(13.0, ed_scale)) if has_icon else 0.0
	var gap: float = float(EnvEditorTheme.scaled(5.0, ed_scale)) if has_icon else 0.0
	var start_x: float = roundf(btn_rect.position.x + (btn_rect.size.x - (icon_sz + gap + tl_size.x)) * 0.5)

	if use_vector_dl:
		var iy: float = roundf(btn_rect.position.y + (btn_rect.size.y - icon_sz) * 0.5)
		_draw_download_glyph(tree, Rect2(start_x, iy, icon_sz, icon_sz), txt_col, ed_scale)
	elif icon_tex != null:
		var iy: float = roundf(btn_rect.position.y + (btn_rect.size.y - icon_sz) * 0.5)
		tree.draw_texture_rect(icon_tex, Rect2(start_x, iy, icon_sz, icon_sz), false, txt_col)

	var text_y: float = roundf(btn_rect.position.y + (btn_rect.size.y - tl_size.y) * 0.5)
	tl.draw(tree.get_canvas_item(), Vector2(start_x + icon_sz + gap, text_y), txt_col)


static func _draw_download_glyph(canvas: CanvasItem, r: Rect2, col: Color, ed_scale: float) -> void:
	var w: float = maxf(1.2, float(EnvEditorTheme.scaled(1.5, ed_scale)))
	var cx: float = r.position.x + r.size.x * 0.5
	var top_y: float = r.position.y + r.size.y * 0.14
	var tip_y: float = r.position.y + r.size.y * 0.68
	var wing: float = r.size.x * 0.25
	canvas.draw_line(Vector2(cx, top_y), Vector2(cx, tip_y), col, w, true)
	canvas.draw_line(Vector2(cx - wing, tip_y - wing), Vector2(cx, tip_y), col, w, true)
	canvas.draw_line(Vector2(cx + wing, tip_y - wing), Vector2(cx, tip_y), col, w, true)
	var tray_y: float = r.position.y + r.size.y * 0.86
	canvas.draw_line(Vector2(r.position.x + r.size.x * 0.16, tray_y), Vector2(r.position.x + r.size.x * 0.84, tray_y), col, w, true)
