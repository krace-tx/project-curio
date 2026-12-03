@tool
extends VBoxContainer

## 跨语言语法与调用链路追踪底部面板。
##
## 定位：展示符号定义、上游调用、下游调用与引用列表，并提供双击行级跳转。
## 核心流程：接收静态索引与异步 clangd 结果 -> 分类去重填充树形视图 -> 双击触发 jump_requested。
## 依赖边界：归属 addons/godot_cpp_ext/editor 仅编辑器态目录，导出打包时整目录剥离。

## 用户发起手动符号追踪信号
signal trace_requested(symbol: String)
## 用户请求重建索引与重启 LSP 服务信号
signal refresh_requested()
## 用户双击某条结果请求源码跳转信号
signal jump_requested(path: String, line: int, column: int)

## 树视图分类展示顺序与对应键名
const _SECTION_KEYS: Array[String] = ["定义", "上游调用", "下游调用", "引用"]

## 符号输入检索框
var _search_edit: LineEdit = null
## 触发追踪按钮
var _trace_btn: Button = null
## 重建索引按钮
var _refresh_btn: Button = null
## 状态标签
var _status_label: Label = null
## 调用链分类树形视图
var _tree: Tree = null
## 当前分类分组节点映射表
var _section_items: Dictionary = {}
## 当前各分类去重键集合
var _section_seen: Dictionary = {}


func _init() -> void:
	custom_minimum_size = Vector2(0, 220)
	_build_ui()


## 搭建极简无冗余工具栏与三列调用链树视图。
func _build_ui() -> void:
	var bar := HBoxContainer.new()
	add_child(bar)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "符号名"
	_search_edit.custom_minimum_size = Vector2(240, 0)
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.text_submitted.connect(_on_search_submitted)
	bar.add_child(_search_edit)

	_trace_btn = Button.new()
	_trace_btn.text = "追踪"
	_trace_btn.pressed.connect(_on_trace_pressed)
	bar.add_child(_trace_btn)

	_refresh_btn = Button.new()
	_refresh_btn.text = "刷新"
	_refresh_btn.pressed.connect(func() -> void: refresh_requested.emit())
	bar.add_child(_refresh_btn)

	_status_label = Label.new()
	_status_label.text = "就绪"
	bar.add_child(_status_label)

	_tree = Tree.new()
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.columns = 3
	_tree.column_titles_visible = true
	_tree.set_column_title(0, "符号")
	_tree.set_column_title(1, "位置")
	_tree.set_column_title(2, "类型")
	_tree.set_column_expand_ratio(0, 2)
	_tree.set_column_expand_ratio(1, 3)
	_tree.set_column_expand_ratio(2, 1)
	_tree.hide_root = true
	_tree.item_activated.connect(_on_tree_item_activated)
	add_child(_tree)


## 更新工具栏状态文本。
func set_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text


## 回填输入框当前查询符号名称。
func set_query_text(symbol: String) -> void:
	if _search_edit != null:
		_search_edit.text = symbol


## 渲染一次完整的静态跨语言追踪结果到四个分类分组下。
func show_trace_result(
	symbol: String,
	definitions: Array,
	callers: Array,
	callees: Array,
	references: Array
) -> void:
	set_query_text(symbol)
	_tree.clear()
	_section_items.clear()
	_section_seen.clear()
	var root: TreeItem = _tree.create_item()
	var buckets: Dictionary = {
		"定义": definitions,
		"上游调用": callers,
		"下游调用": callees,
		"引用": references,
	}
	for sec_key: String in _SECTION_KEYS:
		var sec_item: TreeItem = _tree.create_item(root)
		sec_item.set_text(0, sec_key)
		sec_item.set_selectable(0, false)
		_section_items[sec_key] = sec_item
		_section_seen[sec_key] = {}
		_append_entries(sec_key, buckets[sec_key] as Array)
		_update_section_header(sec_key)


## 异步增量合入 clangd LSP 返回结果并自动按路径与行号去重。
func merge_lsp_section(section_key: String, entries: Array) -> void:
	if not _section_items.has(section_key):
		return
	_append_entries(section_key, entries)
	_update_section_header(section_key)


func _append_entries(section_key: String, entries: Array) -> void:
	var sec_item: TreeItem = _section_items[section_key] as TreeItem
	var seen: Dictionary = _section_seen[section_key] as Dictionary
	for raw: Variant in entries:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw as Dictionary
		var path: String = str(entry.get("path", ""))
		var line: int = int(entry.get("line", 0))
		var col: int = int(entry.get("column", 0))
		var dedup_key: String = "%s|%d" % [ProjectSettings.localize_path(path), line]
		if seen.has(dedup_key):
			continue
		seen[dedup_key] = true
		var child: TreeItem = _tree.create_item(sec_item)
		var sym_text: String = str(entry.get("symbol", "")).strip_edges()
		if sym_text.is_empty():
			sym_text = path.get_file()
		child.set_text(0, sym_text)
		child.set_text(1, "%s:%d" % [_format_display_path(path), line + 1])
		child.set_text(2, _format_kind_label(str(entry.get("kind", "call"))))
		child.set_metadata(0, {"path": path, "line": line, "column": col})


func _update_section_header(section_key: String) -> void:
	var sec_item: TreeItem = _section_items[section_key] as TreeItem
	var seen: Dictionary = _section_seen[section_key] as Dictionary
	sec_item.set_text(0, "%s · %d" % [section_key, seen.size()])


func _format_display_path(raw_path: String) -> String:
	var loc: String = ProjectSettings.localize_path(raw_path)
	if loc.begins_with("res://"):
		return loc.substr(6)
	return raw_path


func _format_kind_label(raw_kind: String) -> String:
	match raw_kind:
		"gd_to_cpp":
			return "GDScript->C++"
		"cpp_class", "cpp_ext_macro":
			return "C++类"
		"cpp_bind":
			return "C++绑定"
		"cpp_func":
			return "C++函数"
		"cpp_signal":
			return "C++信号"
		"cpp_lsp_def":
			return "clangd定义"
		"cpp_lsp_in":
			return "clangd上游"
		"cpp_lsp_out":
			return "clangd下游"
		"cpp_lsp_ref":
			return "clangd引用"
		"gd_class":
			return "GDScript类"
		"gd_func":
			return "GDScript函数"
		"gd_signal", "signal":
			return "信号"
		"command":
			return "命令派发"
		_:
			return "调用"


func _on_search_submitted(text: String) -> void:
	var clean: String = text.strip_edges()
	if not clean.is_empty():
		trace_requested.emit(clean)


func _on_trace_pressed() -> void:
	var clean: String = _search_edit.text.strip_edges()
	if not clean.is_empty():
		trace_requested.emit(clean)


func _on_tree_item_activated() -> void:
	var item: TreeItem = _tree.get_selected()
	if item == null:
		return
	var meta: Variant = item.get_metadata(0)
	if meta is Dictionary:
		var info: Dictionary = meta as Dictionary
		var path: String = str(info.get("path", ""))
		if not path.is_empty():
			jump_requested.emit(path, int(info.get("line", 0)), int(info.get("column", 0)))
