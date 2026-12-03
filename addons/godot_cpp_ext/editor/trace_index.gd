@tool
extends RefCounted

## GDScript 与 C++ 跨语言符号及调用链路静态索引器。
##
## 定位：免编译提取工程 .gd 脚本、native C++ 类与 ClassDB 绑定映射，支持跨语言上下游链路秒级检索。
## 核心流程：遍历源码树 -> 解析类定义/方法/信号/绑定宏 -> 建立 caller 与 callee 双向索引图。
## 依赖边界：归属 addons/godot_cpp_ext/editor 仅编辑器态目录，导出打包时整目录剥离，禁止反向依赖业务层。

## 默认参与索引扫描的工程目录清单
const _DEFAULT_ROOTS: Array[String] = ["res://src", "res://addons/godot_cpp_ext/cpp"]
## 跳过扫描的目录名黑名单
const _SKIP_DIRS: Dictionary = {".godot": true, ".git": true, "assets": true, "bin": true, "toolchain": true}
## 调用扫描时忽略的高频语法关键字
const _CALL_IGNORE: Dictionary = {
	"assert": true, "elif": true, "for": true, "if": true, "match": true,
	"preload": true, "print": true, "return": true, "super": true, "switch": true,
	"typeof": true, "while": true, "D_METHOD": true, "GDCLASS": true,
	"ERR_FAIL_COND": true, "ERR_FAIL_COND_V": true, "ERR_FAIL_NULL": true,
}

## 符号定义字典：symbol -> Array[Dictionary]
var _definitions: Dictionary = {}
## 方法作用域与出向调用表：caller_key -> Array[Dictionary]
var _outgoing_edges: Dictionary = {}
## 被调用者反向索引：callee_name -> Array[Dictionary]
var _incoming_edges: Dictionary = {}
## 标识符出现点简表：symbol -> Array[Dictionary]
var _references: Dictionary = {}
## 文件内方法作用域表：file_path -> Array[Dictionary]
var _file_scopes: Dictionary = {}
## C++ 原生类集合，用于标识跨语言调用边
var _cpp_classes: Dictionary = {}
## 索引是否已构建完成
var _built: bool = false
## 最近一次构建统计摘要
var _stats: Dictionary = {}

## 常用正则匹配器缓存
var _re_gd_class: RegEx = RegEx.new()
var _re_gd_func: RegEx = RegEx.new()
var _re_gd_signal: RegEx = RegEx.new()
var _re_call: RegEx = RegEx.new()
var _re_cpp_class: RegEx = RegEx.new()
var _re_cpp_ext: RegEx = RegEx.new()
var _re_cpp_bind: RegEx = RegEx.new()
var _re_cpp_static: RegEx = RegEx.new()
var _re_cpp_sig: RegEx = RegEx.new()
var _re_cpp_impl: RegEx = RegEx.new()
var _regex_ready: bool = false


## 清空并全量重建跨语言符号与调用关系索引，返回统计摘要。
func rebuild(roots: PackedStringArray = PackedStringArray(_DEFAULT_ROOTS)) -> Dictionary:
	var t0: int = Time.get_ticks_msec()
	_ensure_regex()
	_definitions.clear()
	_outgoing_edges.clear()
	_incoming_edges.clear()
	_references.clear()
	_file_scopes.clear()
	_cpp_classes.clear()

	var gd_files: Array[String] = []
	var cpp_files: Array[String] = []
	for root: String in roots:
		_collect_files(root, gd_files, cpp_files)

	for cpp_path: String in cpp_files:
		_index_cpp_file(cpp_path)
	for gd_path: String in gd_files:
		_index_gd_file(gd_path)

	_built = true
	var edge_total: int = 0
	for k: String in _outgoing_edges.keys():
		edge_total += (_outgoing_edges[k] as Array).size()
	_stats = {
		"gd_files": gd_files.size(),
		"cpp_files": cpp_files.size(),
		"symbols": _definitions.size(),
		"edges": edge_total,
		"elapsed_ms": Time.get_ticks_msec() - t0,
	}
	return _stats


## 返回索引是否已经构建过。
func is_built() -> bool:
	return _built


## 返回最近一次索引统计摘要字典。
func get_stats() -> Dictionary:
	return _stats.duplicate()


## 查询符号定义列表，优先返回精确类限定匹配项。
func find_definitions(symbol: String, owner_class: String = "") -> Array[Dictionary]:
	var clean: String = symbol.strip_edges()
	var results: Array[Dictionary] = []
	if clean.is_empty():
		return results
	if not owner_class.is_empty():
		var scoped: String = owner_class + "." + clean
		for d: Dictionary in _definitions.get(scoped, []):
			results.append(d.duplicate())
	for d: Dictionary in _definitions.get(clean, []):
		results.append(d.duplicate())
	return _dedup_entries(results)


## 查询符号的上游调用方列表，自动标注 GDScript 到 C++ 跨语言边。
func find_callers(symbol: String, owner_class: String = "") -> Array[Dictionary]:
	var clean: String = symbol.strip_edges()
	var raw: Array = _incoming_edges.get(clean, [])
	var out: Array[Dictionary] = []
	for edge_v: Variant in raw:
		var edge: Dictionary = edge_v as Dictionary
		if not owner_class.is_empty() and not str(edge.get("receiver", "")).is_empty():
			var recv: String = str(edge.get("receiver", ""))
			if recv != owner_class and not recv.begins_with("_"):
				continue
		var is_cross: bool = str(edge.get("caller_lang", "")) == "gd" and _cpp_classes.has(clean)
		if str(edge.get("caller_lang", "")) == "gd" and _is_cpp_bound_callee(clean, owner_class):
			is_cross = true
		out.append({
			"symbol": _format_scope_name(edge),
			"path": str(edge.get("caller_file", "")),
			"line": int(edge.get("line", 0)),
			"column": 0,
			"kind": "gd_to_cpp" if is_cross else str(edge.get("kind", "call")),
		})
	return _dedup_entries(out)


## 查询指定文件与行号所属函数内部的全部下游调用列表。
func find_callees_at(res_path: String, line: int) -> Array[Dictionary]:
	var scopes: Array = _file_scopes.get(res_path, [])
	var matched_scope: String = ""
	for sc_v: Variant in scopes:
		var sc: Dictionary = sc_v as Dictionary
		if line >= int(sc.get("start_line", 0)) and line <= int(sc.get("end_line", 999999)):
			matched_scope = str(sc.get("scope_key", ""))
			break
	if matched_scope.is_empty():
		return []
	var out: Array[Dictionary] = []
	for edge_v: Variant in _outgoing_edges.get(matched_scope, []):
		var edge: Dictionary = edge_v as Dictionary
		var callee: String = str(edge.get("callee", ""))
		var recv: String = str(edge.get("receiver", ""))
		var target_defs: Array[Dictionary] = find_definitions(callee, recv)
		var target_path: String = str(edge.get("caller_file", ""))
		var target_line: int = int(edge.get("line", 0))
		if not target_defs.is_empty():
			target_path = str(target_defs[0].get("path", target_path))
			target_line = int(target_defs[0].get("line", target_line))
		out.append({
			"symbol": (recv + "." + callee) if not recv.is_empty() else callee,
			"path": target_path,
			"line": target_line,
			"column": 0,
			"kind": str(edge.get("kind", "call")),
		})
	return _dedup_entries(out)


## 按符号名检索工程内所有出现点，用于快速引用预览。
func find_references(symbol: String) -> Array[Dictionary]:
	var clean: String = symbol.strip_edges()
	var out: Array[Dictionary] = []
	for item_v: Variant in _references.get(clean, []):
		out.append((item_v as Dictionary).duplicate())
	return _dedup_entries(out)


## 编译各语言词法正则模式，仅在首次索引前初始化一次。
func _ensure_regex() -> void:
	if _regex_ready:
		return
	_regex_ready = true
	_re_gd_class.compile("^\\s*class_name\\s+([A-Za-z_][A-Za-z0-9_]*)")
	_re_gd_func.compile("^\\s*(?:static\\s+)?func\\s+([A-Za-z_][A-Za-z0-9_]*)")
	_re_gd_signal.compile("^\\s*signal\\s+([A-Za-z_][A-Za-z0-9_]*)")
	_re_call.compile("(?:([A-Za-z_][A-Za-z0-9_]*)\\s*(?:\\.|::|->)\\s*)?([A-Za-z_][A-Za-z0-9_]*)\\s*\\(")
	_re_cpp_class.compile("^\\s*(?:class|struct)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*:")
	_re_cpp_ext.compile("GODOT_EXT_CLASS\\s*\\(\\s*([A-Za-z_][A-Za-z0-9_]*)")
	_re_cpp_bind.compile("bind_method\\s*\\(\\s*D_METHOD\\s*\\(\\s*\"([A-Za-z_][A-Za-z0-9_]*)\"")
	_re_cpp_static.compile("bind_static_method\\s*\\(\\s*\"([A-Za-z_][A-Za-z0-9_]*)\"\\s*,\\s*D_METHOD\\s*\\(\\s*\"([A-Za-z_][A-Za-z0-9_]*)\"")
	_re_cpp_sig.compile("ADD_SIGNAL\\s*\\(\\s*MethodInfo\\s*\\(\\s*\"([A-Za-z_][A-Za-z0-9_]*)\"")
	_re_cpp_impl.compile("([A-Za-z_][A-Za-z0-9_]*)\\s*\\([^;]*\\)\\s*(?:const\\s*)?(?:noexcept\\s*)?(?:override\\s*)?\\{")


## 递归收集目录下合法的 .gd 与 C/C++ 源文件清单。
func _collect_files(dir_path: String, gd_files: Array[String], cpp_files: Array[String]) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while not name.is_empty():
		if not name.begins_with(".") and not _SKIP_DIRS.has(name):
			var full: String = dir_path.path_join(name)
			if dir.current_is_dir():
				_collect_files(full, gd_files, cpp_files)
			else:
				var ext: String = name.get_extension().to_lower()
				if ext == "gd":
					gd_files.append(full)
				elif ext == "cpp" or ext == "cc" or ext == "h" or ext == "hpp":
					cpp_files.append(full)
		name = dir.get_next()


## 解析单个 C++ 文件中的类、ClassDB 绑定方法、信号与本地调用边。
func _index_cpp_file(res_path: String) -> void:
	var text: String = FileAccess.get_file_as_string(res_path)
	if text.is_empty():
		return
	var lines: PackedStringArray = text.split("\n")
	var current_class: String = res_path.get_file().get_basename()
	var current_scope: String = ""
	var scope_start: int = 0
	var scopes: Array = []

	for idx: int in range(lines.size()):
		var ln: String = lines[idx]
		var m_cls: RegExMatch = _re_cpp_class.search(ln)
		if m_cls != null:
			current_class = m_cls.get_string(1)
			_cpp_classes[current_class] = true
			_add_def(current_class, res_path, idx, "cpp_class", current_class)
		var m_ext: RegExMatch = _re_cpp_ext.search(ln)
		if m_ext != null:
			var ext_cls: String = m_ext.get_string(1)
			_cpp_classes[ext_cls] = true
			_add_def(ext_cls, res_path, idx, "cpp_ext_macro", ext_cls)
		var m_static: RegExMatch = _re_cpp_static.search(ln)
		if m_static != null:
			var cls_name: String = m_static.get_string(1)
			var m_name: String = m_static.get_string(2)
			_cpp_classes[cls_name] = true
			_add_def(m_name, res_path, idx, "cpp_bind", cls_name)
			_add_def(cls_name + "." + m_name, res_path, idx, "cpp_bind", cls_name)
		var m_bind: RegExMatch = _re_cpp_bind.search(ln)
		if m_bind != null:
			var gd_method: String = m_bind.get_string(1)
			_add_def(gd_method, res_path, idx, "cpp_bind", current_class)
			_add_def(current_class + "." + gd_method, res_path, idx, "cpp_bind", current_class)
		var m_sig: RegExMatch = _re_cpp_sig.search(ln)
		if m_sig != null:
			_add_def(m_sig.get_string(1), res_path, idx, "cpp_signal", current_class)
		var m_impl: RegExMatch = _re_cpp_impl.search(ln)
		if m_impl != null and not ln.strip_edges().begins_with("if") and not ln.strip_edges().begins_with("for"):
			if not current_scope.is_empty():
				scopes.append({"scope_key": current_scope, "start_line": scope_start, "end_line": idx - 1})
			var fn_name: String = m_impl.get_string(1)
			current_scope = res_path + "::" + fn_name
			scope_start = idx
			_add_def(fn_name, res_path, idx, "cpp_func", current_class)
			_add_def(current_class + "." + fn_name, res_path, idx, "cpp_func", current_class)
		if not current_scope.is_empty():
			_scan_line_calls(ln, idx, res_path, current_class, current_scope, "cpp")

	if not current_scope.is_empty():
		scopes.append({"scope_key": current_scope, "start_line": scope_start, "end_line": lines.size() - 1})
	if not scopes.is_empty():
		_file_scopes[res_path] = scopes


## 解析单个 GDScript 文件中的 class_name、func、signal 与出向调用边。
func _index_gd_file(res_path: String) -> void:
	var text: String = FileAccess.get_file_as_string(res_path)
	if text.is_empty():
		return
	var lines: PackedStringArray = text.split("\n")
	var current_class: String = res_path.get_file().get_basename()
	var current_scope: String = ""
	var scope_start: int = 0
	var scopes: Array = []

	for idx: int in range(lines.size()):
		var ln: String = lines[idx]
		var trimmed: String = ln.strip_edges()
		if trimmed.begins_with("#") or trimmed.is_empty():
			continue
		var m_cls: RegExMatch = _re_gd_class.search(ln)
		if m_cls != null:
			current_class = m_cls.get_string(1)
			_add_def(current_class, res_path, idx, "gd_class", current_class)
			continue
		var m_sig: RegExMatch = _re_gd_signal.search(ln)
		if m_sig != null:
			var sig_name: String = m_sig.get_string(1)
			_add_def(sig_name, res_path, idx, "gd_signal", current_class)
			continue
		var m_fn: RegExMatch = _re_gd_func.search(ln)
		if m_fn != null:
			if not current_scope.is_empty():
				scopes.append({"scope_key": current_scope, "start_line": scope_start, "end_line": idx - 1})
			var fn_name: String = m_fn.get_string(1)
			current_scope = res_path + "::" + fn_name
			scope_start = idx
			_add_def(fn_name, res_path, idx, "gd_func", current_class)
			_add_def(current_class + "." + fn_name, res_path, idx, "gd_func", current_class)
			continue
		if not current_scope.is_empty():
			_scan_line_calls(ln, idx, res_path, current_class, current_scope, "gd")

	if not current_scope.is_empty():
		scopes.append({"scope_key": current_scope, "start_line": scope_start, "end_line": lines.size() - 1})
	if not scopes.is_empty():
		_file_scopes[res_path] = scopes


## 扫描单行代码中的调用与信号表达，并写入双向索引表。
func _scan_line_calls(ln: String, line_idx: int, res_path: String, owner_cls: String, scope_key: String, lang: String) -> void:
	for m: RegExMatch in _re_call.search_all(ln):
		var recv: String = m.get_string(1)
		var callee: String = m.get_string(2)
		if callee.is_empty() or _CALL_IGNORE.has(callee):
			continue
		var kind: String = "call"
		if callee == "emit" or callee == "emit_signal" or callee == "connect":
			kind = "signal"
		elif not recv.is_empty() and (recv.ends_with("Command") or callee == "execute"):
			kind = "command"
		var caller_fn: String = scope_key.get_slice("::", 1)
		var edge: Dictionary = {
			"caller_file": res_path,
			"caller_class": owner_cls,
			"caller_func": caller_fn,
			"caller_lang": lang,
			"line": line_idx,
			"callee": callee,
			"receiver": recv,
			"kind": kind,
		}
		_add_edge(scope_key, callee, edge)
		_add_ref(callee, res_path, line_idx, kind)
		if not recv.is_empty():
			_add_ref(recv, res_path, line_idx, "ref")


func _add_def(symbol: String, res_path: String, line_idx: int, kind: String, owner_cls: String) -> void:
	var list: Array = _definitions.get(symbol, [])
	list.append({"symbol": symbol, "path": res_path, "line": line_idx, "column": 0, "kind": kind, "owner": owner_cls})
	_definitions[symbol] = list


func _add_ref(symbol: String, res_path: String, line_idx: int, kind: String) -> void:
	var list: Array = _references.get(symbol, [])
	list.append({"symbol": symbol, "path": res_path, "line": line_idx, "column": 0, "kind": kind})
	_references[symbol] = list


func _add_edge(scope_key: String, callee: String, edge: Dictionary) -> void:
	var out_list: Array = _outgoing_edges.get(scope_key, [])
	out_list.append(edge)
	_outgoing_edges[scope_key] = out_list
	var in_list: Array = _incoming_edges.get(callee, [])
	in_list.append(edge)
	_incoming_edges[callee] = in_list


func _is_cpp_bound_callee(callee: String, owner_class: String) -> bool:
	var defs: Array = _definitions.get(callee, []) if owner_class.is_empty() else _definitions.get(owner_class + "." + callee, _definitions.get(callee, []))
	for d_v: Variant in defs:
		var k: String = str((d_v as Dictionary).get("kind", ""))
		if k.begins_with("cpp_"):
			return true
	return false


func _format_scope_name(edge: Dictionary) -> String:
	var cls_name: String = str(edge.get("caller_class", ""))
	var fn_name: String = str(edge.get("caller_func", ""))
	return (cls_name + "." + fn_name) if not cls_name.is_empty() else fn_name


func _dedup_entries(entries: Array[Dictionary]) -> Array[Dictionary]:
	var seen: Dictionary = {}
	var out: Array[Dictionary] = []
	for item: Dictionary in entries:
		var key: String = "%s|%s|%d" % [str(item.get("symbol", "")), str(item.get("path", "")), int(item.get("line", 0))]
		if seen.has(key):
			continue
		seen[key] = true
		out.append(item)
	return out
