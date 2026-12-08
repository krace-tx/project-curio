@tool
class_name AddressableEditorTheme
extends RefCounted

## 采样 Godot 4 原生 EditorTheme 中性色阶、原生样式盒、图标与容量格式化工具。
##
## 定位：确保 Addressables 主工作区与 Godot 编辑器原生场景树、文件系统及检视器保持完全一致的视觉风格。
## 核心流程：动态读取 EditorInterface.get_editor_theme 色板与样式 -> 构建原生内凹树容器、分类标题栏与扁平工具按钮。
## 依赖边界：归属 addons/addressables/editor，纯无状态编辑器原生主题桥接工具类。

#region Fallback Neutral Palette
const _FALLBACK_BASE: Color = Color(0.161, 0.161, 0.161, 1.0)
const _FALLBACK_INSET: Color = Color(0.106, 0.106, 0.106, 1.0)
const _FALLBACK_CATEGORY: Color = Color(0.224, 0.224, 0.224, 1.0)
const _FALLBACK_SEPARATOR: Color = Color(0.0, 0.0, 0.0, 0.40)
const _FALLBACK_FONT: Color = Color(1.0, 1.0, 1.0, 0.75)
const _FALLBACK_STRONG: Color = Color(1.0, 1.0, 1.0, 0.88)
const _FALLBACK_MUTED: Color = Color(1.0, 1.0, 1.0, 0.52)
const _FALLBACK_ACCENT: Color = Color(0.337, 0.620, 1.0, 1.0)
const _FALLBACK_OK: Color = Color(0.451, 0.949, 0.502, 1.0)
const _FALLBACK_WARN: Color = Color(0.831, 0.780, 0.620, 1.0)
const _FALLBACK_ERR: Color = Color(1.0, 0.471, 0.420, 1.0)
#endregion


#region Theme & Scale Queries
## 获取当前 Godot 编辑器主题实例，非编辑器环境返回 null。
static func editor_theme() -> Theme:
	if Engine.is_editor_hint() and EditorInterface.has_method("get_editor_theme"):
		return EditorInterface.get_editor_theme()
	return null


## 获取当前编辑器 DPI 缩放倍率，非编辑器环境回退 1.0。
static func editor_scale() -> float:
	if Engine.is_editor_hint():
		return maxf(1.0, EditorInterface.get_editor_scale())
	return 1.0


## 按编辑器缩放倍率换算整数像素尺寸。
static func scaled(px: float, factor: float) -> int:
	return roundi(px * factor)
#endregion


#region Native Editor Colors
## 面板基础底色，对应 Editor.base_color。
static func color_base() -> Color:
	return _editor_color(&"base_color", _FALLBACK_BASE)


## 树与列表内凹背景色，对应 Editor.dark_color_1。
static func color_inset() -> Color:
	return _editor_color(&"dark_color_1", _FALLBACK_INSET)


## 正文标准文字色，对应 Editor.font_color。
static func color_font() -> Color:
	return _editor_color(&"font_color", _FALLBACK_FONT)


## 分组标题与高亮文字色，对应 Editor.highlighted_font_color。
static func color_strong() -> Color:
	return _editor_color(&"highlighted_font_color", _FALLBACK_STRONG)


## 次要路径与统计说明色，对应 Editor.readonly_font_color。
static func color_muted() -> Color:
	var c: Color = _editor_color(&"readonly_font_color", _FALLBACK_MUTED)
	return Color(c.r, c.g, c.b, minf(c.a, 0.58))


## 编辑器主题强调色，对应 Editor.accent_color。
static func color_accent() -> Color:
	return _editor_color(&"accent_color", _FALLBACK_ACCENT)


## 成功状态色，对应 Editor.success_color。
static func color_ok() -> Color:
	return _editor_color(&"success_color", _FALLBACK_OK)


## 警告状态色，对应 Editor.warning_color。
static func color_warn() -> Color:
	return _editor_color(&"warning_color", _FALLBACK_WARN)


## 错误状态色，对应 Editor.error_color。
static func color_err() -> Color:
	return _editor_color(&"error_color", _FALLBACK_ERR)


## 文件系统目录图标原生着色，对应 FileDialog.folder_icon_color。
static func color_folder() -> Color:
	var th: Theme = editor_theme()
	if th != null and th.has_color(&"folder_icon_color", &"FileDialog"):
		return th.get_color(&"folder_icon_color", &"FileDialog")
	return Color.WHITE


static func _editor_color(color_name: StringName, fallback: Color) -> Color:
	var th: Theme = editor_theme()
	if th != null and th.has_color(color_name, &"Editor"):
		return th.get_color(color_name, &"Editor")
	return fallback
#endregion


#region Native Icons
## 安全读取 Godot 编辑器内置图标，无头环境下回退占位纹理避免 TreeItem 报错。
static func icon(icon_name: StringName) -> Texture2D:
	var th: Theme = editor_theme()
	if th != null and th.has_icon(icon_name, &"EditorIcons"):
		return th.get_icon(icon_name, &"EditorIcons")
	var ph: PlaceholderTexture2D = PlaceholderTexture2D.new()
	ph.size = Vector2(16.0, 16.0)
	return ph


## 根据资源路径后缀匹配对应的编辑器原生文件类型图标。
static func file_icon(vpath: String) -> Texture2D:
	var ext: String = vpath.get_extension().to_lower()
	match ext:
		"tscn", "scn":
			return icon(&"PackedScene")
		"gd", "gdc":
			return icon(&"Script")
		"gdshader", "shader":
			return icon(&"Shader")
		"tres", "res":
			return icon(&"ResourcePreloader")
		"png", "jpg", "jpeg", "webp", "svg", "ktx":
			return icon(&"ImageTexture")
		"glb", "gltf", "fbx", "obj":
			return icon(&"Mesh")
		"wav", "ogg", "mp3":
			return icon(&"AudioStream")
		"json", "cfg", "toml", "md", "txt":
			return icon(&"TextFile")
		_:
			return icon(&"File")


## 为按钮绑定编辑器原生图标。
static func bind_icon(btn: Button, icon_name: StringName) -> void:
	if btn != null:
		btn.icon = icon(icon_name)
#endregion


#region Native StyleBoxes & Controls
## 为顶栏操作按钮应用 Godot 原生 FlatButton 样式变体。
static func style_toolbar_button(btn: Button) -> void:
	if btn == null:
		return
	btn.theme_type_variation = &"FlatButton"
	btn.focus_mode = Control.FOCUS_NONE


## 构建主屏顶部原生扁平工具栏底板样式。
static func make_toolbar_style(factor: float) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = color_base()
	sb.border_color = _editor_color(&"separator_color", _FALLBACK_SEPARATOR)
	sb.border_width_bottom = 1
	sb.content_margin_left = scaled(6.0, factor)
	sb.content_margin_right = scaled(6.0, factor)
	sb.content_margin_top = scaled(4.0, factor)
	sb.content_margin_bottom = scaled(4.0, factor)
	return sb


## 构建与 FileSystemDock 一致的暗色内凹树容器底板样式。
static func make_tree_well_style(factor: float) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = color_inset()
	sb.set_corner_radius_all(scaled(3.0, factor))
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	return sb


## 构建与右侧原生 Inspector 一致的属性侧栏底板样式。
static func make_inspector_panel_style(factor: float) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = color_base()
	sb.content_margin_left = scaled(8.0, factor)
	sb.content_margin_right = scaled(6.0, factor)
	sb.content_margin_top = scaled(2.0, factor)
	sb.content_margin_bottom = scaled(6.0, factor)
	return sb


## 构建与 EditorInspectorCategory 一致的属性分组标题条样式。
static func make_category_header_style(factor: float) -> StyleBox:
	var th: Theme = editor_theme()
	if th != null and th.has_stylebox(&"bg", &"EditorInspectorCategory"):
		var dup: StyleBox = th.get_stylebox(&"bg", &"EditorInspectorCategory").duplicate()
		dup.content_margin_left = scaled(8.0, factor)
		dup.content_margin_right = scaled(8.0, factor)
		dup.content_margin_top = scaled(5.0, factor)
		dup.content_margin_bottom = scaled(5.0, factor)
		return dup
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = _FALLBACK_CATEGORY
	sb.set_corner_radius_all(scaled(4.0, factor))
	sb.content_margin_left = scaled(8.0, factor)
	sb.content_margin_right = scaled(8.0, factor)
	sb.content_margin_top = scaled(5.0, factor)
	sb.content_margin_bottom = scaled(5.0, factor)
	return sb
#endregion


#region Byte Formatters
## 将字节数格式化为紧凑可读的容量字符串。
static func format_bytes(byte_count: int) -> String:
	if byte_count <= 0:
		return "0 B"
	if byte_count < 1024:
		return "%d B" % byte_count
	if byte_count < 1024 * 1024:
		return "%.1f KB" % (float(byte_count) / 1024.0)
	return "%.2f MB" % (float(byte_count) / (1024.0 * 1024.0))


## 查询虚拟路径在磁盘上的物理字节数。
static func get_file_bytes(vpath: String) -> int:
	if vpath.is_empty() or not FileAccess.file_exists(vpath):
		return 0
	var fa: FileAccess = FileAccess.open(vpath, FileAccess.READ)
	if fa == null:
		return 0
	return int(fa.get_length())
#endregion
