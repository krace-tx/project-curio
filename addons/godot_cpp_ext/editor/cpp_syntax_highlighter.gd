@tool
extends EditorSyntaxHighlighter

## Godot 编辑器 C/C++ 原生语法高亮器。
##
## 定位：为 ScriptEditor 内打开的 C/C++ 与头文件提供编辑器原生主题配色高亮。
## 核心流程：缓存多行注释状态 -> 同步编辑器高亮调色板 -> 逐行扫描预处理器/注释/字符串/数字/关键字并产出 color_map。
## 依赖边界：归属 addons/godot_cpp_ext/editor 仅编辑器态目录，导出打包时整目录剥离，不引入项目业务依赖。

## 注册在 Edit -> Syntax Highlighter 菜单中的显示名称
const _HIGHLIGHTER_NAME: String = "C++"
## 自动关联的 C/C++ 源文件与头文件扩展名
const _SUPPORTED_LANGS: Array[String] = ["c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "inl"]

## 块注释状态：普通代码态
const _STATE_NORMAL: int = 0
## 块注释状态：普通多行注释态
const _STATE_BLOCK_COMMENT: int = 1
## 块注释状态：文档块注释态
const _STATE_DOC_COMMENT: int = 2

## 流程控制关键字集合
const _CONTROL_FLOW_WORDS: Dictionary = {
	"break": true, "case": true, "catch": true, "co_await": true, "co_return": true,
	"co_yield": true, "continue": true, "default": true, "do": true, "else": true,
	"for": true, "goto": true, "if": true, "return": true, "switch": true,
	"throw": true, "try": true, "while": true,
}

## C++20 语法关键字集合
const _KEYWORD_WORDS: Dictionary = {
	"alignas": true, "alignof": true, "asm": true, "auto": true, "class": true,
	"concept": true, "const": true, "const_cast": true, "consteval": true,
	"constexpr": true, "constinit": true, "decltype": true, "delete": true,
	"dynamic_cast": true, "enum": true, "explicit": true, "export": true,
	"extern": true, "false": true, "final": true, "friend": true, "inline": true,
	"mutable": true, "namespace": true, "new": true, "noexcept": true,
	"nullptr": true, "operator": true, "override": true, "private": true,
	"protected": true, "public": true, "reinterpret_cast": true, "requires": true,
	"sizeof": true, "static": true, "static_assert": true, "static_cast": true,
	"struct": true, "template": true, "this": true, "thread_local": true,
	"true": true, "typedef": true, "typeid": true, "typename": true, "union": true,
	"using": true, "virtual": true, "volatile": true,
}

## 原生基础类型与定宽整数类型集合
const _BASE_TYPE_WORDS: Dictionary = {
	"bool": true, "char": true, "char16_t": true, "char32_t": true, "char8_t": true,
	"double": true, "float": true, "int": true, "int16_t": true, "int32_t": true,
	"int64_t": true, "int8_t": true, "intptr_t": true, "long": true,
	"ptrdiff_t": true, "real_t": true, "short": true, "signed": true,
	"size_t": true, "uint16_t": true, "uint32_t": true, "uint64_t": true,
	"uint8_t": true, "uintptr_t": true, "unsigned": true, "void": true,
	"wchar_t": true,
}

## STL 与 godot-cpp 核心类型命名空间集合
const _ENGINE_TYPE_WORDS: Dictionary = {
	"AABB": true, "Array": true, "Basis": true, "Callable": true, "CanvasItem": true,
	"ClassDB": true, "Color": true, "Control": true, "Dictionary": true,
	"Engine": true, "MethodInfo": true, "Node": true, "Node2D": true,
	"Node3D": true, "NodePath": true, "Object": true, "PackedByteArray": true,
	"PackedColorArray": true, "PackedFloat32Array": true, "PackedFloat64Array": true,
	"PackedInt32Array": true, "PackedInt64Array": true, "PackedStringArray": true,
	"PackedVector2Array": true, "PackedVector3Array": true, "Plane": true,
	"PropertyInfo": true, "Quaternion": true, "Rect2": true, "Ref": true,
	"RefCounted": true, "Resource": true, "Signal": true, "String": true,
	"StringName": true, "Transform2D": true, "Transform3D": true, "TypedArray": true,
	"UtilityFunctions": true, "Variant": true, "Vector2": true, "Vector2i": true,
	"Vector3": true, "Vector3i": true, "Vector4": true, "WorkerThreadPool": true,
	"array": true, "atomic": true, "ext": true, "godot": true, "map": true,
	"mutex": true, "optional": true, "pair": true, "set": true, "shared_ptr": true,
	"span": true, "std": true, "string": true, "string_view": true, "tuple": true,
	"unique_ptr": true, "unordered_map": true, "unordered_set": true, "variant": true,
	"vector": true, "weak_ptr": true,
}

## 默认编辑器配色表
const _DEFAULT_PALETTE: Dictionary = {
	"text_color": Color(0.67, 0.67, 0.67),
	"symbol_color": Color(0.73, 0.87, 1.0),
	"keyword_color": Color(1.0, 1.0, 0.7),
	"control_flow_keyword_color": Color(1.0, 0.85, 0.7),
	"base_type_color": Color(0.64, 1.0, 0.83),
	"engine_type_color": Color(0.51, 0.83, 1.0),
	"user_type_color": Color(0.42, 0.67, 0.93),
	"comment_color": Color(0.4, 0.4, 0.4),
	"doc_comment_color": Color(0.5, 0.6, 0.7),
	"string_color": Color(0.94, 0.43, 0.75),
	"number_color": Color(0.92, 0.58, 0.2),
	"function_color": Color(0.4, 0.64, 0.81),
	"member_variable_color": Color(0.9, 0.31, 0.35),
}

## 当前生效主题配色调色板
var _palette: Dictionary = {}
## 调色板是否已完成初始化加载
var _palette_loaded: bool = false
## 行尾多行块注释状态缓存表
var _block_comment_end_state: Dictionary = {}


## 返回语法高亮器显示名称。
func _get_name() -> String:
	return _HIGHLIGHTER_NAME


## 返回支持自动关联的 C/C++ 文件后缀清单。
func _get_supported_languages() -> PackedStringArray:
	return PackedStringArray(_SUPPORTED_LANGS)


## 按引擎契约为新标签页实例化独立高亮器副本。
func _create() -> EditorSyntaxHighlighter:
	var script_res: Script = get_script() as Script
	return script_res.new() as EditorSyntaxHighlighter


## 清空多行注释状态缓存。
func _clear_highlighting_cache() -> void:
	_block_comment_end_state.clear()


## 清空缓存并重新同步当前编辑器主题颜色设置。
func _update_cache() -> void:
	_block_comment_end_state.clear()
	_refresh_theme_colors()


## 计算并返回指定行的列色彩映射字典。
func _get_line_syntax_highlighting(line: int) -> Dictionary:
	var te: TextEdit = get_text_edit()
	if te == null or line < 0 or line >= te.get_line_count():
		return {}
	if not _palette_loaded:
		_refresh_theme_colors()
	var state: int = _resolve_entry_block_state(te, line)
	return _tokenize_line(te.get_line(line), line, state)


## 从编辑器设置同步最新语法配色，无头环境自动回落至默认配色。
func _refresh_theme_colors() -> void:
	_palette = _DEFAULT_PALETTE.duplicate()
	_palette_loaded = true
	if not Engine.is_editor_hint():
		return
	var es: EditorSettings = EditorInterface.get_editor_settings()
	if es == null:
		return
	for key: String in _DEFAULT_PALETTE.keys():
		var path: String = "text_editor/theme/highlighting/" + key
		if es.has_setting(path):
			_palette[key] = es.get_setting(path)


## 正向非递归推导目标行起始时的多行块注释进入状态。
func _resolve_entry_block_state(te: TextEdit, target_line: int) -> int:
	if target_line <= 0:
		return _STATE_NORMAL
	if _block_comment_end_state.has(target_line - 1):
		return int(_block_comment_end_state[target_line - 1])
	var scan_from: int = target_line - 1
	while scan_from > 0 and not _block_comment_end_state.has(scan_from - 1):
		scan_from -= 1
	var state: int = int(_block_comment_end_state.get(scan_from - 1, _STATE_NORMAL))
	for i: int in range(scan_from, target_line):
		state = _scan_block_comment_state(te.get_line(i), state)
		_block_comment_end_state[i] = state
	return state


## 仅计算单行末尾遗留的块注释状态，供前置行快速推进使用。
func _scan_block_comment_state(text: String, entry_state: int) -> int:
	var state: int = entry_state
	var n: int = text.length()
	var i: int = 0
	while i < n:
		if state != _STATE_NORMAL:
			var close_pos: int = text.find("*/", i)
			if close_pos < 0:
				return state
			state = _STATE_NORMAL
			i = close_pos + 2
			continue
		var c: String = text[i]
		if c == "\"" or c == "'":
			i = _skip_quoted_literal(text, i, c)
		elif c == "/" and i + 1 < n and text[i + 1] == "/":
			return _STATE_NORMAL
		elif c == "/" and i + 1 < n and text[i + 1] == "*":
			state = _STATE_DOC_COMMENT if (i + 2 < n and text[i + 2] == "*") else _STATE_BLOCK_COMMENT
			i += 2
		else:
			i += 1
	return state


## 逐列扫描单行文本产出 Godot TextEdit 要求的稀疏颜色变化映射表。
func _tokenize_line(text: String, line_idx: int, entry_state: int) -> Dictionary:
	var color_map: Dictionary = {}
	var n: int = text.length()
	var state: int = entry_state
	var i: int = 0
	var state_box: Array[int] = [state]
	var prev_col: Array[Color] = [Color(-1, -1, -1)]
	var in_preproc: bool = state == _STATE_NORMAL and _starts_with_preprocessor(text)

	while i < n:
		if state_box[0] != _STATE_NORMAL:
			var c_key: String = "doc_comment_color" if state_box[0] == _STATE_DOC_COMMENT else "comment_color"
			var close_pos: int = text.find("*/", i)
			if close_pos < 0:
				_emit_color(color_map, i, _palette[c_key], prev_col)
				break
			_emit_color(color_map, i, _palette[c_key], prev_col)
			state_box[0] = _STATE_NORMAL
			i = close_pos + 2
			continue

		var ch: String = text[i]
		if ch == " " or ch == "\t":
			i += 1
			continue
		if ch == "/" and i + 1 < n:
			var nxt: String = text[i + 1]
			if nxt == "/":
				var line_key: String = "doc_comment_color" if (i + 2 < n and (text[i + 2] == "/" or text[i + 2] == "!")) else "comment_color"
				_emit_color(color_map, i, _palette[line_key], prev_col)
				break
			if nxt == "*":
				state_box[0] = _STATE_DOC_COMMENT if (i + 2 < n and text[i + 2] == "*") else _STATE_BLOCK_COMMENT
				var block_key: String = "doc_comment_color" if state_box[0] == _STATE_DOC_COMMENT else "comment_color"
				_emit_color(color_map, i, _palette[block_key], prev_col)
				i += 2
				continue

		i = _consume_code_token(text, i, n, in_preproc, color_map, prev_col)

	_block_comment_end_state[line_idx] = state_box[0]
	return color_map


## 消费普通代码态下的单个词法单元并写入对应主题色，返回下一扫描列索引。
func _consume_code_token(text: String, i: int, n: int, in_preproc: bool, color_map: Dictionary, prev_col: Array[Color]) -> int:
	var ch: String = text[i]
	if ch == "#" and in_preproc:
		var end_dir: int = _scan_ident_end(text, i + 1, n)
		_emit_color(color_map, i, _palette["keyword_color"], prev_col)
		return end_dir
	if in_preproc and ch == "<":
		var end_hdr: int = text.find(">", i + 1)
		if end_hdr > i:
			_emit_color(color_map, i, _palette["string_color"], prev_col)
			return end_hdr + 1
	if ch == "\"" or ch == "'":
		var end_str: int = _skip_quoted_literal(text, i, ch)
		_emit_color(color_map, i, _palette["string_color"], prev_col)
		return end_str
	if _is_digit_char(ch) or (ch == "." and i + 1 < n and _is_digit_char(text[i + 1])):
		var end_num: int = _scan_number_end(text, i, n)
		_emit_color(color_map, i, _palette["number_color"], prev_col)
		return end_num
	if _is_ident_start(ch):
		var end_id: int = _scan_ident_end(text, i, n)
		var word: String = text.substr(i, end_id - i)
		_emit_color(color_map, i, _classify_word_color(text, i, end_id, word), prev_col)
		return end_id
	_emit_color(color_map, i, _palette["symbol_color"], prev_col)
	return i + 1


## 判定标识符所属语法类别并返回主题颜色。
func _classify_word_color(text: String, start_col: int, end_col: int, word: String) -> Color:
	if _CONTROL_FLOW_WORDS.has(word):
		return _palette["control_flow_keyword_color"]
	if _KEYWORD_WORDS.has(word):
		return _palette["keyword_color"]
	if _BASE_TYPE_WORDS.has(word):
		return _palette["base_type_color"]
	if _ENGINE_TYPE_WORDS.has(word):
		return _palette["engine_type_color"]
	if _is_macro_ident(word):
		return _palette["user_type_color"]
	if _is_followed_by_lparen(text, end_col):
		return _palette["function_color"]
	if _is_preceded_by_member_op(text, start_col):
		return _palette["member_variable_color"]
	return _palette["text_color"]


## 仅在色彩发生变化时记录稀疏颜色段，避免冗余条目。
func _emit_color(color_map: Dictionary, col: int, col_val: Color, prev_col: Array[Color]) -> void:
	if col_val == prev_col[0]:
		return
	prev_col[0] = col_val
	color_map[col] = {"color": col_val}


## 判断当前行首个非空白字符是否为预处理指令前导符。
func _starts_with_preprocessor(text: String) -> bool:
	var n: int = text.length()
	for idx: int in range(n):
		var c: String = text[idx]
		if c == " " or c == "\t":
			continue
		return c == "#"
	return false


## 跳过双引号或单引号字面量并返回闭合引号后的索引。
func _skip_quoted_literal(text: String, start_idx: int, quote: String) -> int:
	var n: int = text.length()
	var i: int = start_idx + 1
	while i < n:
		var c: String = text[i]
		if c == "\\":
			i += 2
			continue
		if c == quote:
			return i + 1
		i += 1
	return n


## 向后扫描数值字面量含进制前缀、小数点、指数与数字分隔符并结束于后缀之后。
func _scan_number_end(text: String, start_idx: int, n: int) -> int:
	var i: int = start_idx
	if i + 1 < n and text[i] == "0" and (text[i + 1] == "x" or text[i + 1] == "X" or text[i + 1] == "b" or text[i + 1] == "B"):
		i += 2
	while i < n:
		var c: String = text[i]
		if (c == "e" or c == "E") and i + 1 < n and (text[i + 1] == "+" or text[i + 1] == "-"):
			i += 2
			continue
		if _is_ident_part(c) or c == "." or c == "'":
			i += 1
			continue
		break
	return i


## 向后扫描合法 C++ 标识符结尾列。
func _scan_ident_end(text: String, start_idx: int, n: int) -> int:
	var i: int = start_idx
	while i < n and _is_ident_part(text[i]):
		i += 1
	return i


## 检测标识符是否为全大写宏命名，至少两个字符且包含大写字母。
func _is_macro_ident(word: String) -> bool:
	if word.length() < 2:
		return false
	var has_upper: bool = false
	for k: int in range(word.length()):
		var code: int = word.unicode_at(k)
		if code >= 97 and code <= 122:
			return false
		if code >= 65 and code <= 90:
			has_upper = true
	return has_upper


## 判断标识符右侧跳过空白后是否紧接函数调用左括号。
func _is_followed_by_lparen(text: String, end_col: int) -> bool:
	var n: int = text.length()
	var k: int = end_col
	while k < n and (text[k] == " " or text[k] == "\t"):
		k += 1
	return k < n and text[k] == "("


## 判断标识符左侧是否紧邻点或箭头成员访问符。
func _is_preceded_by_member_op(text: String, start_col: int) -> bool:
	if start_col >= 1 and text[start_col - 1] == ".":
		return true
	return start_col >= 2 and text.substr(start_col - 2, 2) == "->"


func _is_digit_char(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return code >= 48 and code <= 57


func _is_ident_start(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code == 95


func _is_ident_part(ch: String) -> bool:
	return _is_ident_start(ch) or _is_digit_char(ch)
