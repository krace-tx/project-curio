@tool
extends EditorPlugin

## 官方 godot-cpp 扩展编辑器插件。
##
## 定位：管理 C/C++ 文件可见性、原生语法高亮、clangd LSP 跳转、跨语言调用链追踪与后台编译。
## 核心流程：入树挂载高亮器/索引器/LSP/追踪面板 -> 拦截 C++ Cmd+Click 与菜单追踪 -> 异步编译刷新索引。
## 依赖边界：归属 addons/godot_cpp_ext/editor 仅编辑器态目录，导出打包时整目录剥离。

## 顶部 C++ 编译菜单项文本
const _MENU_LABEL: String = "Build C++ Extensions"
## 顶部语法链路追踪菜单项文本
const _TRACE_MENU_LABEL: String = "Trace Symbol Chain"
## 底部语法链路追踪面板标题
const _DOCK_TITLE: String = "Syntax Trace"
## 注册为纯文本可见的 C/C++ 文件扩展名
const _CPP_EXTS: Array[String] = ["c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "inl", "cmake"]
## 自动挂载 C++ 语法高亮与符号跳转的扩展名
const _CPP_HIGHLIGHT_EXTS: Array[String] = ["c", "cc", "cpp", "cxx", "h", "hh", "hpp", "hxx", "inl"]

const _CppSyntaxHighlighter: GDScript = preload("res://addons/godot_cpp_ext/editor/cpp_syntax_highlighter.gd")
const _ClangdLspClient: GDScript = preload("res://addons/godot_cpp_ext/editor/clangd_lsp_client.gd")
const _TraceIndex: GDScript = preload("res://addons/godot_cpp_ext/editor/trace_index.gd")
const _SyntaxTraceDock: GDScript = preload("res://addons/godot_cpp_ext/editor/syntax_trace_dock.gd")

## 后台编译线程实例
var _build_thread: Thread = null
## 注册到 ScriptEditor 的 C++ 语法高亮器原型实例
var _cpp_highlighter: EditorSyntaxHighlighter = null
## 已挂载高亮器与跳转信号的编辑器实例集合
var _patched_editor_ids: Dictionary = {}
## 常驻 clangd LSP 进程客户端
var _lsp_client: RefCounted = null
## 跨语言静态调用链索引器
var _trace_index: RefCounted = null
## 底部语法追踪面板实例
var _trace_dock: Control = null


func _enter_tree() -> void:
	call_deferred("_ensure_cpp_textfile_extensions")
	_register_cpp_syntax_highlighter()
	_init_trace_dock()
	add_tool_menu_item(_MENU_LABEL, _on_build_requested)
	add_tool_menu_item(_TRACE_MENU_LABEL, _on_trace_current_symbol)
	call_deferred("_init_trace_services")


func _exit_tree() -> void:
	_teardown_trace_services()
	_unregister_cpp_syntax_highlighter()
	remove_tool_menu_item(_MENU_LABEL)
	remove_tool_menu_item(_TRACE_MENU_LABEL)
	if _build_thread != null and _build_thread.is_started():
		_build_thread.wait_to_finish()
	_build_thread = null


## 初始化并挂载底部 Syntax Trace 面板。
func _init_trace_dock() -> void:
	_trace_dock = _SyntaxTraceDock.new() as Control
	_trace_dock.connect("trace_requested", _on_dock_trace_requested)
	_trace_dock.connect("refresh_requested", _on_dock_refresh_requested)
	_trace_dock.connect("jump_requested", _jump_to_location)
	add_control_to_bottom_panel(_trace_dock, _DOCK_TITLE)


## 延迟启动跨语言索引器与 clangd 后台进程，避免阻塞编辑器初始化。
func _init_trace_services() -> void:
	_trace_index = _TraceIndex.new()
	_lsp_client = _ClangdLspClient.new()
	var stats: Dictionary = _trace_index.call("rebuild") as Dictionary
	_restart_lsp_if_available()
	_update_trace_dock_status(stats)


## 安全释放 LSP 进程、底部面板与高亮器跳转信号连接。
func _teardown_trace_services() -> void:
	if _lsp_client != null:
		_lsp_client.call("stop")
	_lsp_client = null
	_trace_index = null
	if _trace_dock != null:
		remove_control_from_bottom_panel(_trace_dock)
		_trace_dock.queue_free()
		_trace_dock = null


## 注册 C++ 语法高亮器到 ScriptEditor，并补全启用前已打开标签页的高亮。
func _register_cpp_syntax_highlighter() -> void:
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	if script_editor == null:
		return
	_cpp_highlighter = _CppSyntaxHighlighter.new() as EditorSyntaxHighlighter
	script_editor.register_syntax_highlighter(_cpp_highlighter)
	if not script_editor.editor_script_changed.is_connected(_on_editor_script_changed):
		script_editor.editor_script_changed.connect(_on_editor_script_changed)
	call_deferred("_apply_highlighter_to_open_cpp_tabs")


## 注销 C++ 语法高亮器，断开心跳信号并恢复已打开标签页兜底高亮器。
func _unregister_cpp_syntax_highlighter() -> void:
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	if script_editor != null:
		if script_editor.editor_script_changed.is_connected(_on_editor_script_changed):
			script_editor.editor_script_changed.disconnect(_on_editor_script_changed)
		if _cpp_highlighter != null:
			script_editor.unregister_syntax_highlighter(_cpp_highlighter)
		for editor: ScriptEditorBase in script_editor.get_open_script_editors():
			var base: CodeEdit = editor.get_base_editor() as CodeEdit
			if base == null:
				continue
			_disconnect_lookup_signals(base)
			if base.syntax_highlighter != null and base.syntax_highlighter.get_script() == _CppSyntaxHighlighter:
				base.syntax_highlighter = SyntaxHighlighter.new()
	_patched_editor_ids.clear()
	_cpp_highlighter = null


## 监听脚本切换信号，同步 C/C++ 高亮与 Cmd+Click 符号跳转挂钩。
func _on_editor_script_changed(_script: Script) -> void:
	_apply_highlighter_to_open_cpp_tabs()


## 为已打开 C/C++ 标签页补挂 C++ 高亮器与 Cmd+Click 跳转信号。
func _apply_highlighter_to_open_cpp_tabs() -> void:
	if _cpp_highlighter == null:
		return
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	if script_editor == null:
		return
	for editor: ScriptEditorBase in script_editor.get_open_script_editors():
		var editor_id: int = editor.get_instance_id()
		if _patched_editor_ids.has(editor_id):
			continue
		var base: CodeEdit = editor.get_base_editor() as CodeEdit
		if base == null:
			continue
		var file_path: String = _resolve_tab_file_path(editor, base)
		if not _CPP_HIGHLIGHT_EXTS.has(file_path.get_extension().to_lower()):
			continue
		_patched_editor_ids[editor_id] = true
		_connect_lookup_signals(base, file_path)
		if base.syntax_highlighter != null and base.syntax_highlighter.get_script() == _CppSyntaxHighlighter:
			continue
		var inst: EditorSyntaxHighlighter = _cpp_highlighter._create()
		if inst == null:
			continue
		editor.add_syntax_highlighter(inst)
		if base.syntax_highlighter == null or base.syntax_highlighter.is_class("EditorPlainTextSyntaxHighlighter"):
			base.syntax_highlighter = inst
			inst.update_cache()


func _connect_lookup_signals(base: CodeEdit, file_path: String) -> void:
	base.symbol_lookup_on_click = true
	var val_cb := _on_code_symbol_validate.bind(base)
	var look_cb := _on_code_symbol_lookup.bind(base, file_path)
	if not base.symbol_validate.is_connected(val_cb):
		base.symbol_validate.connect(val_cb)
	if not base.symbol_lookup.is_connected(look_cb):
		base.symbol_lookup.connect(look_cb)


func _disconnect_lookup_signals(base: CodeEdit) -> void:
	for conn: Dictionary in base.symbol_validate.get_connections():
		if (conn["callable"] as Callable).get_object() == self:
			base.symbol_validate.disconnect(conn["callable"] as Callable)
	for conn: Dictionary in base.symbol_lookup.get_connections():
		if (conn["callable"] as Callable).get_object() == self:
			base.symbol_lookup.disconnect(conn["callable"] as Callable)


func _on_code_symbol_validate(symbol: String, base: CodeEdit) -> void:
	base.set_symbol_lookup_word_as_valid(not symbol.strip_edges().is_empty())


func _on_code_symbol_lookup(symbol: String, line: int, column: int, base: CodeEdit, file_path: String) -> void:
	var abs_path: String = ProjectSettings.globalize_path(file_path)
	if _lsp_client != null and bool(_lsp_client.call("is_ready")):
		_lsp_client.call("sync_document", abs_path, base.text)
		_lsp_client.call("request_definition", abs_path, line, column, func(locs: Array) -> void:
			if not locs.is_empty():
				var first: Dictionary = locs[0] as Dictionary
				_jump_to_location(str(first.get("path", "")), int(first.get("line", 0)), int(first.get("column", 0)))
				return
			_fallback_jump_by_index(symbol)
		)
	else:
		_fallback_jump_by_index(symbol)


func _fallback_jump_by_index(symbol: String) -> void:
	if _trace_index == null:
		return
	var defs: Array = _trace_index.call("find_definitions", symbol) as Array
	if not defs.is_empty():
		var first: Dictionary = defs[0] as Dictionary
		_jump_to_location(str(first.get("path", "")), int(first.get("line", 0)), int(first.get("column", 0)))


## 按已编辑资源路径、标签页提示文本与标题优先级解析当前文本页路径。
func _resolve_tab_file_path(editor: ScriptEditorBase, base: CodeEdit) -> String:
	var editor_hl: EditorSyntaxHighlighter = base.syntax_highlighter as EditorSyntaxHighlighter
	if editor_hl != null:
		var edited_res: Object = editor_hl._get_edited_resource()
		if edited_res is Resource and not (edited_res as Resource).resource_path.is_empty():
			return (edited_res as Resource).resource_path
	var tabs: TabContainer = editor.get_parent() as TabContainer
	if tabs != null:
		var idx: int = editor.get_index()
		var tip: String = tabs.get_tab_tooltip(idx).strip_edges()
		if not tip.get_extension().is_empty():
			return tip
		return tabs.get_tab_title(idx).strip_edges().trim_suffix("*")
	return ""


## 从当前光标位置发起跨语言符号调用链追踪。
func _on_trace_current_symbol() -> void:
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	if script_editor == null:
		return
	var current: ScriptEditorBase = script_editor.get_current_editor()
	if current == null:
		make_bottom_panel_item_visible(_trace_dock)
		return
	var base: CodeEdit = current.get_base_editor() as CodeEdit
	if base == null:
		return
	var line: int = base.get_caret_line()
	var col: int = base.get_caret_column()
	var symbol: String = base.get_word_under_caret()
	if symbol.is_empty():
		symbol = base.get_selected_text().strip_edges()
	var path: String = _resolve_tab_file_path(current, base)
	_trace_symbol(symbol, path, line, col, base.text)


func _on_dock_trace_requested(symbol: String) -> void:
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	var path: String = ""
	var line: int = -1
	var col: int = 0
	var text: String = ""
	if script_editor != null and script_editor.get_current_editor() != null:
		var cur: ScriptEditorBase = script_editor.get_current_editor()
		var base: CodeEdit = cur.get_base_editor() as CodeEdit
		if base != null:
			path = _resolve_tab_file_path(cur, base)
			line = base.get_caret_line()
			col = base.get_caret_column()
			text = base.text
	_trace_symbol(symbol, path, line, col, text)


func _on_dock_refresh_requested() -> void:
	if _trace_index == null:
		_trace_index = _TraceIndex.new()
	var stats: Dictionary = _trace_index.call("rebuild") as Dictionary
	_restart_lsp_if_available()
	_update_trace_dock_status(stats)


## 执行静态跨语言追踪并按需叠加热 clangd 精确定义、引用与调用层次。
func _trace_symbol(symbol: String, source_path: String = "", line: int = -1, col: int = 0, text: String = "") -> void:
	var clean: String = symbol.strip_edges()
	if clean.is_empty() or _trace_dock == null:
		return
	if _trace_index == null:
		_trace_index = _TraceIndex.new()
	if not bool(_trace_index.call("is_built")):
		_trace_index.call("rebuild")
	var defs: Array = _trace_index.call("find_definitions", clean) as Array
	var callers: Array = _trace_index.call("find_callers", clean) as Array
	var callees: Array = _trace_index.call("find_callees_at", source_path, line) as Array if (not source_path.is_empty() and line >= 0) else []
	var refs: Array = _trace_index.call("find_references", clean) as Array
	_trace_dock.call("show_trace_result", clean, defs, callers, callees, refs)
	make_bottom_panel_item_visible(_trace_dock)
	if not _CPP_HIGHLIGHT_EXTS.has(source_path.get_extension().to_lower()) or line < 0:
		return
	if _lsp_client == null or not bool(_lsp_client.call("is_ready")):
		return
	var abs_path: String = ProjectSettings.globalize_path(source_path)
	_lsp_client.call("sync_document", abs_path, text)
	_lsp_client.call("request_definition", abs_path, line, col, func(locs: Array) -> void:
		var items: Array[Dictionary] = []
		for loc_v: Variant in locs:
			var loc: Dictionary = loc_v as Dictionary
			items.append({"symbol": clean, "path": loc.get("path", ""), "line": loc.get("line", 0), "column": loc.get("column", 0), "kind": "cpp_lsp_def"})
		if _trace_dock != null:
			_trace_dock.call("merge_lsp_section", "定义", items)
	)
	_lsp_client.call("request_call_hierarchy", abs_path, line, col, func(ch: Dictionary) -> void:
		if _trace_dock != null:
			_trace_dock.call("merge_lsp_section", "上游调用", ch.get("incoming", []))
			_trace_dock.call("merge_lsp_section", "下游调用", ch.get("outgoing", []))
	)
	_lsp_client.call("request_references", abs_path, line, col, func(locs: Array) -> void:
		var items: Array[Dictionary] = []
		for loc_v: Variant in locs:
			var loc: Dictionary = loc_v as Dictionary
			items.append({"symbol": clean, "path": loc.get("path", ""), "line": loc.get("line", 0), "column": loc.get("column", 0), "kind": "cpp_lsp_ref"})
		if _trace_dock != null:
			_trace_dock.call("merge_lsp_section", "引用", items)
	)


## 打开工程脚本、文本资源或外部路径并精确定位到指定行列。
func _jump_to_location(raw_path: String, line: int, column: int) -> void:
	if raw_path.is_empty():
		return
	var local_path: String = ProjectSettings.localize_path(raw_path)
	if local_path.begins_with("res://"):
		var res: Resource = ResourceLoader.load(local_path)
		if res is Script:
			EditorInterface.edit_script(res as Script, maxi(1, line + 1), maxi(1, column + 1), true)
			return
		if res != null:
			EditorInterface.edit_resource(res)
			call_deferred("_focus_line_in_current_editor", maxi(0, line), maxi(0, column))
			return
	OS.shell_open(ProjectSettings.globalize_path(raw_path))


func _focus_line_in_current_editor(line: int, column: int) -> void:
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	if script_editor == null:
		return
	script_editor.goto_line(line)
	var current: ScriptEditorBase = script_editor.get_current_editor()
	if current == null:
		return
	var base: CodeEdit = current.get_base_editor() as CodeEdit
	if base != null:
		base.set_caret_line(line)
		base.set_caret_column(column)
		base.center_viewport_to_caret()


func _restart_lsp_if_available() -> void:
	if _lsp_client == null:
		return
	var ws_root: String = ProjectSettings.globalize_path("res://").trim_suffix("/")
	var db_dir: String = _ClangdLspClient.find_compile_commands_dir(ws_root)
	if not db_dir.is_empty():
		_lsp_client.call("start", ws_root, db_dir)


func _update_trace_dock_status(stats: Dictionary) -> void:
	if _trace_dock == null:
		return
	var lsp_state: String = "clangd在线" if (_lsp_client != null and bool(_lsp_client.call("is_running"))) else "仅静态索引"
	_trace_dock.call("set_status", "%s · %d符号" % [lsp_state, int(stats.get("symbols", 0))])


## 自动将 C/C++ 头文件与源文件后缀注入编辑器文件系统可见列表。
func _ensure_cpp_textfile_extensions() -> void:
	var es: EditorSettings = EditorInterface.get_editor_settings()
	if es == null:
		return
	var raw: String = str(es.get_setting("docks/filesystem/textfile_extensions"))
	var items: PackedStringArray = raw.split(",", false)
	var changed: bool = false
	for ext: String in _CPP_EXTS:
		if not items.has(ext):
			items.append(ext)
			changed = true
	if changed:
		es.set_setting("docks/filesystem/textfile_extensions", ",".join(items))
		var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
		if fs != null and not fs.is_scanning():
			fs.call_deferred("scan")


## 启动后台线程执行主机动态库增量编译，避免阻塞编辑器主线程。
func _on_build_requested() -> void:
	if _build_thread != null and _build_thread.is_alive():
		push_warning("[GodotCppExt] Build is already running.")
		return
	if _build_thread != null and _build_thread.is_started():
		_build_thread.wait_to_finish()
	var script_abs: String = ProjectSettings.globalize_path("res://addons/godot_cpp_ext/toolchain/build.py")
	_build_thread = Thread.new()
	_build_thread.start(_run_build_worker.bind(script_abs))


## 后台线程构建执行体。
func _run_build_worker(script_abs: String) -> void:
	var out: Array = []
	var code: int = OS.execute("python3", [script_abs, "--universal"], out, true)
	call_deferred("_on_build_finished", code, out)


## 主线程回收构建线程并输出编译日志。
func _on_build_finished(exit_code: int, lines: Array) -> void:
	if _build_thread != null and _build_thread.is_started():
		_build_thread.wait_to_finish()
	_build_thread = null
	for line: Variant in lines:
		var msg: String = str(line).strip_edges()
		if not msg.is_empty():
			print(msg)
	if exit_code != 0:
		push_error("[GodotCppExt] Build failed with exit code %d" % exit_code)
	else:
		print("[GodotCppExt] Build succeeded.")
		_on_dock_refresh_requested()
