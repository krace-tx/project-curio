extends Control

## 单节点自绘覆盖层，负责渲染 L1 极简胶囊条、诊断卡片、嵌入微图表与四通道帧率曲线

const COLOR_CARD_BG: Color = Color(0.05, 0.07, 0.11, 0.80)
const COLOR_CARD_BORDER: Color = Color(0.18, 0.25, 0.35, 0.65)
const COLOR_HEADER_BG: Color = Color(0.08, 0.12, 0.18, 0.86)
const COLOR_TITLE: Color = Color(0.28, 0.78, 0.98)
const COLOR_LABEL: Color = Color(0.66, 0.73, 0.82)
const COLOR_SUBTEXT: Color = Color(0.48, 0.56, 0.67)
const COLOR_SHADOW: Color = Color(0.0, 0.0, 0.0, 0.88)
const COLOR_PSO_SPIKE: Color = Color(0.98, 0.36, 0.72, 0.78)

## 卡片表格数值分级着色：索引依次对应 OK 正常低噪冷灰白、WARN 预算预警琥珀色、CRIT 越限告警亮红色
const SEVERITY_COLORS: Array[Color] = [
	# Severity.OK：正常达标数值
	Color(0.84, 0.89, 0.94),
	# Severity.WARN：接近预算或存在增量预警
	Color(0.99, 0.76, 0.28),
	# Severity.CRIT：超过硬预算上限或出现泄漏告警
	Color(0.99, 0.40, 0.42),
]

## 胶囊徽标与卡片左边状态竖条着色：索引依次对应 OK 翡翠绿、WARN 亮琥珀、CRIT 告警红
const STATUS_ACCENT_COLORS: Array[Color] = [
	# Severity.OK：健康通行状态指示
	Color(0.35, 0.88, 0.62),
	# Severity.WARN：性能预警提示色
	Color(0.99, 0.76, 0.28),
	# Severity.CRIT：严重卡顿或泄漏告警色
	Color(0.99, 0.40, 0.42),
]

## UNIT GRAPH 四通道实时波形颜色：依次对应 Frm 总帧间隔、Game 脚本逻辑、Draw 渲染提交、GPU 显卡执行
const SERIES_COLORS: Array[Color] = [
	# Frm：主循环总帧间隔 ms 曲线
	Color(0.96, 0.38, 0.42),
	# Game：_process 主线程逻辑 ms 曲线
	Color(0.35, 0.88, 0.62),
	# Draw：RenderingServer 提交 CPU 耗时 ms 曲线
	Color(0.32, 0.76, 0.98),
	# GPU：视口显卡管线执行 ms 曲线
	Color(0.98, 0.78, 0.28),
]

const GRAPH_CAPACITY: int = 240

var _hud_scale: float = 1.0
var _cards: Array[Dictionary] = []
var _screen_entries: Array[Dictionary] = []
var _graph_visible: bool = false
var _graph_series: Dictionary = {}
var _strip_state: Dictionary = {}
var _bottom_reserve: float = 0.0

var _sample_scratch: PackedFloat32Array = PackedFloat32Array()
var _poly_scratch: PackedVector2Array = PackedVector2Array()
var _pso_scratch: PackedByteArray = PackedByteArray()
var _pso_event_count: int = 0

var _mono_font: Font = null
var _sb_card: StyleBoxFlat = null
var _sb_strip: StyleBoxFlat = null
var _sb_pills: Array[StyleBoxFlat] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_sample_scratch.resize(GRAPH_CAPACITY)
	_poly_scratch.resize(GRAPH_CAPACITY)
	_pso_scratch.resize(GRAPH_CAPACITY)
	_pso_scratch.fill(0)
	_init_font_and_styles()
	_sync_to_viewport_size()
	if get_viewport() != null:
		get_viewport().size_changed.connect(_sync_to_viewport_size)


func _init_font_and_styles() -> void:
	if DisplayServer.get_name() != "headless":
		var sys := SystemFont.new()
		sys.font_names = PackedStringArray([
			"SF Mono",
			"Menlo",
			"JetBrains Mono",
			"Consolas",
			"Roboto Mono",
			"DejaVu Sans Mono",
			"monospace",
		])
		_mono_font = sys

	_sb_card = _make_stylebox(COLOR_CARD_BG, COLOR_CARD_BORDER, 6, 1)
	_sb_strip = _make_stylebox(Color(0.04, 0.06, 0.10, 0.86), Color(0.20, 0.30, 0.42, 0.72), 8, 1)
	_sb_pills = [
		_make_stylebox(Color(0.10, 0.26, 0.22, 0.82), Color(0.32, 0.85, 0.64, 0.72), 5, 1),
		_make_stylebox(Color(0.28, 0.20, 0.06, 0.88), Color(0.99, 0.76, 0.28, 0.85), 5, 1),
		_make_stylebox(Color(0.32, 0.09, 0.10, 0.90), Color(0.99, 0.40, 0.42, 0.90), 5, 1),
	]


func _make_stylebox(bg: Color, border: Color, radius: int, border_w: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_corner_radius_all(radius)
	sb.set_border_width_all(border_w)
	return sb


func _resolve_font() -> Font:
	if _mono_font != null:
		return _mono_font
	return ThemeDB.fallback_font


func _sync_to_viewport_size() -> void:
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var vp_size: Vector2 = vp.get_visible_rect().size
	if not vp_size.is_finite() or vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return
	size = vp_size
	queue_redraw()


## 设置全局缩放倍率并立即触发重绘
func set_hud_scale(p_scale: float) -> void:
	_hud_scale = clampf(p_scale, 0.75, 2.0)
	queue_redraw()


## 返回当前 HUD 绘制缩放倍率
func get_hud_scale() -> float:
	return _hud_scale


## 注入节流刷新后的统计快照、状态条、曲线事件点与底部交互遮挡高度
func set_render_state(
	p_cards: Array[Dictionary],
	p_screen_entries: Array[Dictionary],
	p_graph_visible: bool,
	p_graph_series: Dictionary,
	p_strip_state: Dictionary = {},
	p_pso_events: PackedByteArray = PackedByteArray(),
	p_bottom_reserve: float = 0.0
) -> void:
	_cards = p_cards
	_screen_entries = p_screen_entries
	_graph_visible = p_graph_visible
	_graph_series = p_graph_series
	_strip_state = p_strip_state
	_bottom_reserve = maxf(0.0, p_bottom_reserve)

	_pso_event_count = mini(p_pso_events.size(), GRAPH_CAPACITY)
	for i: int in range(_pso_event_count):
		_pso_scratch[i] = p_pso_events[i]
	queue_redraw()


func _draw() -> void:
	var font: Font = _resolve_font()
	if font == null:
		return

	var view_rect: Rect2 = get_viewport_rect()
	if not view_rect.size.is_finite() or view_rect.size.x <= 1.0 or view_rect.size.y <= 1.0:
		return
	if size != view_rect.size:
		size = view_rect.size

	var safe_rect: Rect2 = _compute_safe_canvas_rect(view_rect.size)
	var usable_bottom: float = safe_rect.end.y
	if _bottom_reserve > 0.0:
		usable_bottom = minf(safe_rect.end.y, view_rect.size.y - _bottom_reserve)
	usable_bottom = maxf(safe_rect.position.y + 40.0, usable_bottom)

	var strip_end_x: float = safe_rect.position.x
	var has_strip: bool = not _strip_state.is_empty()
	if has_strip:
		var strip_rect: Rect2 = _draw_l1_strip(font, safe_rect)
		strip_end_x = strip_rect.end.x

	var msg_top_y: float = safe_rect.position.y + (36.0 * _hud_scale if has_strip else 0.0)
	_draw_screen_messages(font, safe_rect, msg_top_y, usable_bottom)

	var graph_rect := Rect2()
	var has_graph: bool = _graph_visible and not _graph_series.is_empty()
	if has_graph:
		graph_rect = _compute_graph_rect(safe_rect, usable_bottom)
		_draw_unit_graph(font, graph_rect)

	var cards_top_y: float = safe_rect.position.y
	var card_w: float = 268.0 * _hud_scale
	var gap: float = 8.0 * _hud_scale
	if has_strip and strip_end_x + gap > safe_rect.end.x - card_w:
		cards_top_y = safe_rect.position.y + 36.0 * _hud_scale
	_draw_stat_cards(font, safe_rect, cards_top_y, usable_bottom, has_graph, graph_rect)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _compute_safe_canvas_rect(vp_size: Vector2) -> Rect2:
	var margin: float = 14.0 * _hud_scale
	var win_id: int = get_viewport().get_window_id() if get_viewport() != null else DisplayServer.MAIN_WINDOW_ID
	var win_size: Vector2i = DisplayServer.window_get_size(win_id)
	var win_pos: Vector2i = DisplayServer.window_get_position(win_id)
	var safe_screen: Rect2i = DisplayServer.get_display_safe_area()
	var top_inset: float = 0.0
	var left_inset: float = 0.0
	var right_inset: float = 0.0
	var bottom_inset: float = 0.0
	# 将操作系统返回的全局屏幕安全区裁剪并投影至当前窗口本地视口坐标系，避让刘海屏与灵动岛
	if win_size.x > 0 and win_size.y > 0 and safe_screen.size.x > 0 and safe_screen.size.y > 0:
		var win_rect := Rect2i(win_pos, win_size)
		var local_safe: Rect2i = win_rect.intersection(safe_screen)
		if local_safe.size.x > 64 and local_safe.size.y > 64:
			var sx: float = vp_size.x / float(win_size.x)
			var sy: float = vp_size.y / float(win_size.y)
			left_inset = maxf(0.0, float(local_safe.position.x - win_pos.x) * sx)
			top_inset = maxf(0.0, float(local_safe.position.y - win_pos.y) * sy)
			right_inset = maxf(0.0, float(win_rect.end.x - local_safe.end.x) * sx)
			bottom_inset = maxf(0.0, float(win_rect.end.y - local_safe.end.y) * sy)

	var pos := Vector2(margin + left_inset, margin + top_inset)
	var size_out := Vector2(
		maxf(120.0, vp_size.x - pos.x - margin - right_inset),
		maxf(120.0, vp_size.y - pos.y - margin - bottom_inset)
	)
	return Rect2(pos, size_out)


func _draw_l1_strip(font: Font, safe_rect: Rect2) -> Rect2:
	var h: float = 28.0 * _hud_scale
	var fsize: int = int(roundf(12.0 * _hud_scale))
	var pad_x: float = 10.0 * _hud_scale
	var seg_gap: float = 10.0 * _hud_scale

	var fps_val: float = float(_strip_state.get("fps", 0.0))
	var frame_ms: float = float(_strip_state.get("frame_ms", 0.0))
	var gpu_ms: float = float(_strip_state.get("gpu_ms", 0.0))
	var dc: int = int(_strip_state.get("draw_calls", 0))
	var vram: float = float(_strip_state.get("vram_mib", 0.0))

	var bound_tag: String = str(_strip_state.get("bound_tag", "OK"))
	var bound_sev: int = clampi(int(_strip_state.get("bound_severity", 0)), 0, 2)
	var hitch_text: String = str(_strip_state.get("hitch_text", ""))
	var hitch_sev: int = clampi(int(_strip_state.get("hitch_severity", 1)), 0, 2)
	var alert_text: String = str(_strip_state.get("alert_text", ""))
	var alert_sev: int = clampi(int(_strip_state.get("alert_severity", 1)), 0, 2)

	var segments: Array[Dictionary] = [
		{"text": "%.0f FPS" % fps_val, "sev": int(_strip_state.get("fps_severity", 0))},
		{"text": "%.1fms" % frame_ms, "sev": int(_strip_state.get("frame_severity", 0))},
		{"text": "GPU %.1f" % gpu_ms, "sev": int(_strip_state.get("gpu_severity", 0))},
		{"text": "DC %d" % dc, "sev": int(_strip_state.get("dc_severity", 0))},
		{"text": "%.0fM" % vram, "sev": 0},
	]

	var content_w: float = pad_x * 2.0 + 14.0 * _hud_scale
	for seg: Dictionary in segments:
		content_w += font.get_string_size(str(seg["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize).x + seg_gap

	var pill_h: float = 18.0 * _hud_scale
	var bound_w: float = _measure_pill_width(font, bound_tag, fsize)
	content_w += bound_w + 4.0 * _hud_scale

	var hitch_w: float = _measure_pill_width(font, hitch_text, fsize) if not hitch_text.is_empty() else 0.0
	if hitch_w > 0.0:
		content_w += hitch_w + 4.0 * _hud_scale

	var alert_w: float = _measure_pill_width(font, alert_text, fsize) if not alert_text.is_empty() else 0.0
	if alert_w > 0.0:
		content_w += alert_w + 4.0 * _hud_scale

	var strip_w: float = minf(safe_rect.size.x, content_w)
	var strip_rect := Rect2(safe_rect.position, Vector2(strip_w, h))
	_sb_strip.draw(get_canvas_item(), strip_rect)

	var max_sev: int = maxi(bound_sev, maxi(int(_strip_state.get("fps_severity", 0)), int(_strip_state.get("frame_severity", 0))))
	if not alert_text.is_empty():
		max_sev = maxi(max_sev, alert_sev)

	var dot_center := Vector2(strip_rect.position.x + pad_x + 3.0 * _hud_scale, strip_rect.position.y + h * 0.5)
	draw_circle(dot_center, 4.0 * _hud_scale, STATUS_ACCENT_COLORS[max_sev])

	var cx: float = dot_center.x + 11.0 * _hud_scale
	var baseline_y: float = strip_rect.position.y + h * 0.5 + float(fsize) * 0.36
	var limit_x: float = strip_rect.end.x - pad_x
	for seg: Dictionary in segments:
		var t: String = str(seg["text"])
		var tw: float = font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize).x
		if cx + tw > limit_x:
			break
		var s: int = clampi(int(seg["sev"]), 0, 2)
		var col: Color = STATUS_ACCENT_COLORS[s] if s > 0 else SEVERITY_COLORS[0]
		_draw_shadow_text(font, Vector2(cx, baseline_y), t, fsize, col, tw + 4.0, HORIZONTAL_ALIGNMENT_LEFT)
		cx += tw + seg_gap

	var pill_y: float = strip_rect.position.y + (h - pill_h) * 0.5
	if cx + bound_w <= limit_x + 4.0:
		_draw_pill(font, Vector2(cx, pill_y), bound_w, pill_h, bound_tag, bound_sev, fsize)
		cx += bound_w + 4.0 * _hud_scale
	if hitch_w > 0.0 and cx + hitch_w <= limit_x + 4.0:
		_draw_pill(font, Vector2(cx, pill_y), hitch_w, pill_h, hitch_text, hitch_sev, fsize)
		cx += hitch_w + 4.0 * _hud_scale
	if alert_w > 0.0 and cx + alert_w <= limit_x + 4.0:
		_draw_pill(font, Vector2(cx, pill_y), alert_w, pill_h, alert_text, alert_sev, fsize)

	return strip_rect


func _draw_screen_messages(font: Font, safe_rect: Rect2, top_y: float, usable_bottom: float) -> void:
	if _screen_entries.is_empty():
		return
	var fsize: int = int(roundf(12.0 * _hud_scale))
	var line_h: float = 19.0 * _hud_scale
	var pad_x: float = 8.0 * _hud_scale
	var max_w: float = minf(safe_rect.size.x * 0.54, 640.0 * _hud_scale)

	var y: float = top_y
	for entry: Dictionary in _screen_entries:
		if y + line_h > usable_bottom - 10.0 * _hud_scale:
			break
		var text: String = str(entry.get("text", ""))
		var rem: float = float(entry.get("remaining", 1.0))
		var alpha: float = clampf(rem / 0.35, 0.0, 1.0) if rem < 0.35 else 1.0
		var col: Color = entry.get("color", Color.WHITE) as Color
		col.a *= alpha

		var measured_w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize).x
		var pill_w: float = minf(max_w, measured_w + pad_x * 2.0)
		var pill_rect := Rect2(Vector2(safe_rect.position.x, y), Vector2(pill_w, line_h))
		var bg := Color(COLOR_CARD_BG.r, COLOR_CARD_BG.g, COLOR_CARD_BG.b, 0.68 * alpha)
		draw_rect(pill_rect, bg, true)
		_draw_shadow_text(
			font,
			Vector2(pill_rect.position.x + pad_x, y + line_h - 5.0 * _hud_scale),
			text,
			fsize,
			col,
			pill_w - pad_x * 2.0,
			HORIZONTAL_ALIGNMENT_LEFT
		)
		y += line_h + 2.0 * _hud_scale


func _draw_stat_cards(
	font: Font,
	safe_rect: Rect2,
	cards_top_y: float,
	usable_bottom: float,
	has_graph: bool,
	graph_rect: Rect2
) -> void:
	if _cards.is_empty():
		return
	var card_w: float = 268.0 * _hud_scale
	var pad_x: float = 10.0 * _hud_scale
	var gap: float = 8.0 * _hud_scale
	var x: float = safe_rect.end.x - card_w
	var y: float = cards_top_y

	for card: Dictionary in _cards:
		var rows: Array = card.get("rows", []) as Array
		if rows.is_empty():
			continue
		var total_h: float = _measure_card_height(card)
		var overlaps_graph_x: bool = has_graph and (x + card_w > graph_rect.position.x) and (x < graph_rect.end.x)
		var col_bottom: float = (graph_rect.position.y - gap) if overlaps_graph_x else usable_bottom

		if y + total_h > col_bottom:
			x -= card_w + gap
			y = cards_top_y
			if x < safe_rect.position.x:
				break
			overlaps_graph_x = has_graph and (x + card_w > graph_rect.position.x) and (x < graph_rect.end.x)
			col_bottom = (graph_rect.position.y - gap) if overlaps_graph_x else usable_bottom
			if y + total_h > col_bottom:
				continue

		_draw_single_card(font, card, Rect2(Vector2(x, y), Vector2(card_w, total_h)), pad_x)
		y += total_h + gap


func _measure_card_height(card: Dictionary) -> float:
	var header_h: float = 24.0 * _hud_scale
	var row_h: float = 19.0 * _hud_scale
	var rows: Array = card.get("rows", []) as Array
	var headers: PackedStringArray = card.get("headers", PackedStringArray()) as PackedStringArray
	var visual: Dictionary = card.get("visual", {}) as Dictionary

	var total: float = header_h + 6.0 * _hud_scale + float(rows.size()) * row_h
	if not headers.is_empty():
		total += 14.0 * _hud_scale
	var kind: String = str(visual.get("kind", ""))
	if kind == "stage_bar" or kind == "ratio_bar":
		total += 22.0 * _hud_scale
	elif kind == "sparkline":
		total += 34.0 * _hud_scale
	return total


func _draw_single_card(font: Font, card: Dictionary, card_rect: Rect2, pad_x: float) -> void:
	var rows: Array = card.get("rows", []) as Array
	var badge: Dictionary = card.get("badge", {}) as Dictionary
	var headers: PackedStringArray = card.get("headers", PackedStringArray()) as PackedStringArray
	var visual: Dictionary = card.get("visual", {}) as Dictionary

	var max_sev: int = clampi(int(badge.get("severity", 0)), 0, 2)
	for r_v: Variant in rows:
		var r: Dictionary = r_v as Dictionary
		max_sev = maxi(max_sev, clampi(int(r.get("severity", 0)), 0, 2))

	_sb_card.draw(get_canvas_item(), card_rect)

	var header_h: float = 24.0 * _hud_scale
	var header_rect := Rect2(card_rect.position, Vector2(card_rect.size.x, header_h))
	draw_rect(header_rect, COLOR_HEADER_BG, true)

	var accent_rect := Rect2(
		Vector2(card_rect.position.x + 1.0, card_rect.position.y + 4.0 * _hud_scale),
		Vector2(2.5 * _hud_scale, card_rect.size.y - 8.0 * _hud_scale)
	)
	draw_rect(accent_rect, STATUS_ACCENT_COLORS[max_sev], true)

	var fsize_title: int = int(roundf(11.0 * _hud_scale))
	var badge_text: String = str(badge.get("text", ""))
	var title_limit_w: float = card_rect.size.x - pad_x * 2.0
	if not badge_text.is_empty():
		var fsize_badge: int = int(roundf(10.0 * _hud_scale))
		var pw: float = _measure_pill_width(font, badge_text, fsize_badge)
		var ph: float = 16.0 * _hud_scale
		var px: float = card_rect.end.x - pad_x - pw
		var py: float = card_rect.position.y + (header_h - ph) * 0.5
		_draw_pill(font, Vector2(px, py), pw, ph, badge_text, int(badge.get("severity", 0)), fsize_badge)
		title_limit_w -= pw + 6.0 * _hud_scale

	_draw_shadow_text(
		font,
		Vector2(card_rect.position.x + pad_x, card_rect.position.y + header_h - 6.0 * _hud_scale),
		str(card.get("title", "")),
		fsize_title,
		COLOR_TITLE,
		title_limit_w,
		HORIZONTAL_ALIGNMENT_LEFT
	)

	var cur_y: float = card_rect.position.y + header_h + 2.0 * _hud_scale
	var inner_w: float = card_rect.size.x - pad_x * 2.0
	var kind: String = str(visual.get("kind", ""))
	if kind == "stage_bar" or kind == "ratio_bar":
		_draw_stacked_bar_visual(font, Rect2(Vector2(card_rect.position.x + pad_x, cur_y), Vector2(inner_w, 20.0 * _hud_scale)), visual)
		cur_y += 22.0 * _hud_scale

	if not headers.is_empty():
		var fsize_hdr: int = int(roundf(10.0 * _hud_scale))
		var hdr_y: float = cur_y + 10.0 * _hud_scale
		var col_b_w: float = 58.0 * _hud_scale
		var col_a_w: float = 58.0 * _hud_scale
		if headers.size() >= 1:
			_draw_shadow_text(
				font,
				Vector2(card_rect.end.x - pad_x - col_b_w - col_a_w - 6.0 * _hud_scale, hdr_y),
				headers[0],
				fsize_hdr,
				COLOR_SUBTEXT,
				col_a_w,
				HORIZONTAL_ALIGNMENT_RIGHT
			)
		if headers.size() >= 2:
			_draw_shadow_text(
				font,
				Vector2(card_rect.end.x - pad_x - col_b_w, hdr_y),
				headers[1],
				fsize_hdr,
				COLOR_SUBTEXT,
				col_b_w,
				HORIZONTAL_ALIGNMENT_RIGHT
			)
		cur_y += 14.0 * _hud_scale

	cur_y = _draw_card_rows(font, rows, card_rect.position.x, card_rect.size.x, cur_y, pad_x)

	if kind == "sparkline":
		var sp_rect := Rect2(Vector2(card_rect.position.x + pad_x, cur_y + 2.0 * _hud_scale), Vector2(inner_w, 28.0 * _hud_scale))
		_draw_sparkline_visual(sp_rect, visual)


func _draw_card_rows(font: Font, rows: Array, card_x: float, card_w: float, start_y: float, pad_x: float) -> float:
	var fsize_row: int = int(roundf(12.0 * _hud_scale))
	var row_h: float = 19.0 * _hud_scale
	var inner_w: float = card_w - pad_x * 2.0
	var col_b_w: float = 58.0 * _hud_scale
	var col_a_w: float = 58.0 * _hud_scale
	var y: float = start_y

	for r_v: Variant in rows:
		var r: Dictionary = r_v as Dictionary
		var sev: int = clampi(int(r.get("severity", 0)), 0, 2)
		var ratio: float = float(r.get("ratio", -1.0))
		if ratio >= 0.0:
			var bar_rect := Rect2(
				Vector2(card_x + pad_x * 0.7, y + 1.0 * _hud_scale),
				Vector2(card_w - pad_x * 1.4, row_h - 3.0 * _hud_scale)
			)
			draw_rect(bar_rect, Color(1.0, 1.0, 1.0, 0.04), true)
			var fill_w: float = bar_rect.size.x * clampf(ratio, 0.0, 1.0)
			if fill_w > 1.0:
				var bar_col: Color = r.get("bar_color", Color(0.0, 0.0, 0.0, 0.0)) as Color
				var c: Color = bar_col if bar_col.a > 0.01 else STATUS_ACCENT_COLORS[sev]
				draw_rect(Rect2(bar_rect.position, Vector2(fill_w, bar_rect.size.y)), Color(c.r, c.g, c.b, 0.20), true)

		var baseline_y: float = y + row_h - 4.0 * _hud_scale
		var val_text: String = str(r.get("value", ""))
		var sub_text: String = str(r.get("sub_value", ""))
		var val_col: Color = SEVERITY_COLORS[sev]
		if sub_text.is_empty():
			_draw_shadow_text(font, Vector2(card_x + pad_x, baseline_y), str(r.get("label", "")), fsize_row, COLOR_LABEL, inner_w * 0.56, HORIZONTAL_ALIGNMENT_LEFT)
			_draw_shadow_text(font, Vector2(card_x + pad_x, baseline_y), val_text, fsize_row, val_col, inner_w, HORIZONTAL_ALIGNMENT_RIGHT)
		else:
			var col_a_x: float = card_x + card_w - pad_x - col_b_w - col_a_w - 6.0 * _hud_scale
			var col_b_x: float = card_x + card_w - pad_x - col_b_w
			_draw_shadow_text(font, Vector2(card_x + pad_x, baseline_y), str(r.get("label", "")), fsize_row, COLOR_LABEL, col_a_x - (card_x + pad_x) - 4.0, HORIZONTAL_ALIGNMENT_LEFT)
			_draw_shadow_text(font, Vector2(col_a_x, baseline_y), val_text, fsize_row, val_col, col_a_w, HORIZONTAL_ALIGNMENT_RIGHT)
			_draw_shadow_text(font, Vector2(col_b_x, baseline_y), sub_text, fsize_row, val_col, col_b_w, HORIZONTAL_ALIGNMENT_RIGHT)
		y += row_h
	return y


func _draw_stacked_bar_visual(font: Font, rect: Rect2, visual: Dictionary) -> void:
	var bar_h: float = 6.0 * _hud_scale
	var bar_rect := Rect2(rect.position, Vector2(rect.size.x, bar_h))
	draw_rect(bar_rect, Color(1.0, 1.0, 1.0, 0.08), true)

	var segments: Array = visual.get("segments", []) as Array
	var sum_val: float = 0.0
	for seg_v: Variant in segments:
		var seg: Dictionary = seg_v as Dictionary
		sum_val += maxf(0.0, float(seg.get("val", 0.0)))

	var budget: float = float(visual.get("budget_ms", visual.get("total", 0.0)))
	var denom: float = maxf(budget, maxf(sum_val, 0.001))
	var cx: float = bar_rect.position.x
	for seg_v: Variant in segments:
		var seg: Dictionary = seg_v as Dictionary
		var v: float = maxf(0.0, float(seg.get("val", 0.0)))
		var w: float = (v / denom) * bar_rect.size.x
		if w >= 1.0:
			var c: Color = seg.get("color", COLOR_TITLE) as Color
			draw_rect(Rect2(Vector2(cx, bar_rect.position.y), Vector2(w, bar_h)), c, true)
			cx += w

	if str(visual.get("kind", "")) == "stage_bar" and budget > 0.0 and sum_val > budget:
		var tick_x: float = bar_rect.position.x + (budget / denom) * bar_rect.size.x
		draw_line(Vector2(tick_x, bar_rect.position.y - 1.0), Vector2(tick_x, bar_rect.end.y + 1.0), Color(1.0, 1.0, 1.0, 0.85), 1.5)

	var fsize_leg: int = int(roundf(9.0 * _hud_scale))
	var lx: float = rect.position.x
	var ly: float = rect.position.y + bar_h + 10.0 * _hud_scale
	for seg_v: Variant in segments:
		var seg: Dictionary = seg_v as Dictionary
		var c: Color = seg.get("color", COLOR_TITLE) as Color
		var lbl: String = str(seg.get("label", ""))
		draw_rect(Rect2(Vector2(lx, ly - 6.0 * _hud_scale), Vector2(6.0 * _hud_scale, 6.0 * _hud_scale)), c, true)
		var tw: float = font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize_leg).x
		_draw_shadow_text(font, Vector2(lx + 8.0 * _hud_scale, ly), lbl, fsize_leg, COLOR_SUBTEXT, tw + 4.0, HORIZONTAL_ALIGNMENT_LEFT)
		lx += tw + 16.0 * _hud_scale


func _draw_sparkline_visual(rect: Rect2, visual: Dictionary) -> void:
	draw_rect(rect, Color(0.03, 0.04, 0.07, 0.72), true)
	var ring: RefCounted = visual.get("ring", null) as RefCounted
	if ring == null:
		return
	var max_ms: float = maxf(1.0, float(visual.get("max_ms", 40.0)))
	var budget_ms: float = float(visual.get("budget_ms", 16.67))
	var line_y: float = rect.end.y - clampf(budget_ms / max_ms, 0.0, 1.0) * rect.size.y
	draw_line(Vector2(rect.position.x, line_y), Vector2(rect.end.x, line_y), Color(0.32, 0.85, 0.58, 0.45), 1.0)

	var count: int = ring.copy_ordered(_sample_scratch)
	if count < 2:
		return
	var pts := PackedVector2Array()
	pts.resize(count)
	var step_x: float = rect.size.x / float(GRAPH_CAPACITY - 1)
	var start_x: float = rect.end.x - step_x * float(count - 1)
	for i: int in range(count):
		var norm_y: float = clampf(_sample_scratch[i] / max_ms, 0.0, 1.0)
		pts[i] = Vector2(start_x + float(i) * step_x, rect.end.y - norm_y * rect.size.y)
	var col: Color = visual.get("color", Color(0.38, 0.86, 0.66)) as Color
	draw_polyline(pts, col, 1.4, true)


func _compute_graph_rect(safe_rect: Rect2, usable_bottom: float) -> Rect2:
	var w: float = minf(380.0 * _hud_scale, safe_rect.size.x * 0.46)
	var h: float = 152.0 * _hud_scale
	var x: float = safe_rect.end.x - w
	var y: float = maxf(safe_rect.position.y, usable_bottom - h)
	return Rect2(Vector2(x, y), Vector2(w, h))


func _draw_unit_graph(font: Font, panel_rect: Rect2) -> void:
	var header_h: float = 24.0 * _hud_scale
	_sb_card.draw(get_canvas_item(), panel_rect)
	draw_rect(Rect2(panel_rect.position, Vector2(panel_rect.size.x, header_h)), COLOR_HEADER_BG, true)

	var plot_rect := Rect2(
		Vector2(panel_rect.position.x + 8.0 * _hud_scale, panel_rect.position.y + header_h + 6.0 * _hud_scale),
		Vector2(panel_rect.size.x - 16.0 * _hud_scale, panel_rect.size.y - header_h - 14.0 * _hud_scale)
	)
	var max_ms: float = 40.0
	var fsize: int = int(roundf(10.0 * _hud_scale))

	_draw_budget_line(font, plot_rect, 16.67, max_ms, "16.6", Color(0.32, 0.85, 0.58, 0.55), fsize)
	_draw_budget_line(font, plot_rect, 33.33, max_ms, "33.3", Color(0.99, 0.74, 0.28, 0.55), fsize)
	_draw_pso_spikes(plot_rect)

	var keys: Array[String] = ["frame", "game", "draw", "gpu"]
	var labels: Array[String] = ["Frm", "Game", "Draw", "GPU"]
	var lx: float = panel_rect.position.x + 10.0 * _hud_scale
	var col_w: float = (panel_rect.size.x - 20.0 * _hud_scale) * 0.25
	for idx: int in range(keys.size()):
		var col: Color = SERIES_COLORS[idx]
		var buf: RefCounted = _graph_series.get(keys[idx], null) as RefCounted
		var ema_v: float = buf.ema() if buf != null else 0.0
		var header_text: String = "%s %.1f" % [labels[idx], ema_v]
		_draw_shadow_text(
			font,
			Vector2(lx, panel_rect.position.y + header_h - 6.0 * _hud_scale),
			header_text,
			fsize,
			col,
			col_w,
			HORIZONTAL_ALIGNMENT_LEFT
		)
		lx += col_w
		if buf == null:
			continue
		var count: int = buf.copy_ordered(_sample_scratch)
		if count < 2:
			continue
		var pts := PackedVector2Array()
		pts.resize(count)
		var step_x: float = plot_rect.size.x / float(GRAPH_CAPACITY - 1)
		var start_x: float = plot_rect.end.x - step_x * float(count - 1)
		for i: int in range(count):
			var norm_y: float = clampf(_sample_scratch[i] / max_ms, 0.0, 1.0)
			pts[i] = Vector2(start_x + float(i) * step_x, plot_rect.end.y - norm_y * plot_rect.size.y)
		draw_polyline(pts, col, 1.6, true)


func _draw_pso_spikes(plot_rect: Rect2) -> void:
	if _pso_event_count <= 0:
		return
	var step_x: float = plot_rect.size.x / float(GRAPH_CAPACITY - 1)
	var start_x: float = plot_rect.end.x - step_x * float(_pso_event_count - 1)
	for i: int in range(_pso_event_count):
		if _pso_scratch[i] > 0:
			var sx: float = start_x + float(i) * step_x
			if sx < plot_rect.position.x or sx > plot_rect.end.x:
				continue
			draw_line(Vector2(sx, plot_rect.position.y), Vector2(sx, plot_rect.end.y), COLOR_PSO_SPIKE, 1.2)
			draw_rect(Rect2(Vector2(sx - 2.0, plot_rect.position.y), Vector2(4.0, 4.0)), COLOR_PSO_SPIKE, true)


func _draw_budget_line(
	font: Font,
	plot_rect: Rect2,
	target_ms: float,
	max_ms: float,
	tag: String,
	col: Color,
	fsize: int
) -> void:
	var norm_y: float = clampf(target_ms / max_ms, 0.0, 1.0)
	var line_y: float = plot_rect.end.y - norm_y * plot_rect.size.y
	draw_line(Vector2(plot_rect.position.x, line_y), Vector2(plot_rect.end.x, line_y), col, 1.0)
	draw_string(font, Vector2(plot_rect.position.x + 2.0, line_y - 2.0), tag, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize, col)


func _measure_pill_width(font: Font, text: String, fsize: int) -> float:
	if text.is_empty():
		return 0.0
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fsize).x + 12.0 * _hud_scale


func _draw_pill(font: Font, pos: Vector2, w: float, h: float, text: String, severity: int, fsize: int) -> void:
	var s: int = clampi(severity, 0, 2)
	_sb_pills[s].draw(get_canvas_item(), Rect2(pos, Vector2(w, h)))
	var text_y: float = pos.y + h * 0.5 + float(fsize) * 0.35
	_draw_shadow_text(font, Vector2(pos.x, text_y), text, fsize, STATUS_ACCENT_COLORS[s], w, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_shadow_text(
	font: Font,
	pos: Vector2,
	text: String,
	font_size: int,
	color: Color,
	max_width: float,
	align: HorizontalAlignment
) -> void:
	var shadow_col := Color(COLOR_SHADOW.r, COLOR_SHADOW.g, COLOR_SHADOW.b, COLOR_SHADOW.a * color.a)
	draw_string(font, pos + Vector2(1.0, 1.0), text, align, max_width, font_size, shadow_col)
	draw_string(font, pos, text, align, max_width, font_size, color)
