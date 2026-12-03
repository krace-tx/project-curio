@tool
extends RefCounted

## 常驻 clangd LSP 进程通信客户端。
##
## 定位：为 Godot 编辑器 C/C++ 代码跳转与调用层次查询提供后台异步 LSP 通道。
## 核心流程：探测 clangd 与 compile_commands.json -> 双向管道拉起进程 -> 后台线程按 Content-Length 解帧 -> 主线程分发回调。
## 依赖边界：归属 addons/godot_cpp_ext/editor 仅编辑器态目录，导出打包时整目录剥离。

## LSP 头部与 JSON 负载分隔字节序列
const _HEADER_SEP: PackedByteArray = [13, 10, 13, 10]
## clangd 二进制常见宿主路径候选清单
const _CLANGD_CANDIDATES: Array[String] = [
	"/usr/bin/clangd",
	"/opt/homebrew/opt/llvm/bin/clangd",
	"/usr/local/opt/llvm/bin/clangd",
]

## 子进程双向标准输入输出管道
var _stdio: FileAccess = null
## 子进程标准错误管道
var _stderr: FileAccess = null
## clangd 子进程 PID
var _pid: int = -1
## 后台读取线程
var _reader_thread: Thread = null
## 读写并发保护互斥锁
var _mutex: Mutex = Mutex.new()
## 线程退出标志
var _should_stop: bool = false
## LSP 初始化握手完成状态
var _initialized: bool = false
## 递增 JSON-RPC 请求序号
var _next_id: int = 1
## 待响应请求回调映射表
var _pending: Dictionary = {}
## 后台线程解码后的主线程响应队列
var _rx_queue: Array[Dictionary] = []
## 已同步文档路径与版本号映射表
var _doc_versions: Dictionary = {}
## 引擎初始化握手请求 ID
var _init_request_id: int = -1


## 探测系统可用的 clangd 可执行文件路径，未找到返回空字符串。
static func find_clangd_binary() -> String:
	for candidate: String in _CLANGD_CANDIDATES:
		if FileAccess.file_exists(candidate):
			return candidate
	var probe_cmd: String = "where" if OS.get_name() == "Windows" else "which"
	var out: Array = []
	if OS.execute(probe_cmd, ["clangd"], out, false) == 0 and not out.is_empty():
		var first_line: String = str(out[0]).split("\n", false)[0].strip_edges()
		if not first_line.is_empty() and FileAccess.file_exists(first_line):
			return first_line
	return ""


## 按优先级检索含 compile_commands.json 的构建目录。
static func find_compile_commands_dir(workspace_root: String) -> String:
	var root: String = workspace_root.trim_suffix("/")
	var candidates: Array[String] = [
		root.path_join("build"),
		root.path_join("build/godot_cpp_ext/macos_dev"),
		root.path_join("build/godot_cpp_ext/linux_dev"),
		root.path_join("build/godot_cpp_ext/windows_dev"),
	]
	for dir_path: String in candidates:
		if FileAccess.file_exists(dir_path.path_join("compile_commands.json")):
			return dir_path
	return ""


## 将宿主绝对路径转换为标准 file URI。
static func abs_path_to_uri(abs_path: String) -> String:
	var norm: String = abs_path.replace("\\", "/")
	if OS.get_name() == "Windows" and not norm.begins_with("/"):
		norm = "/" + norm
	return "file://" + norm.uri_encode().replace("%2F", "/").replace("%3A", ":")


## 将 file URI 还原为宿主绝对路径。
static func uri_to_abs_path(uri: String) -> String:
	if not uri.begins_with("file://"):
		return uri
	var raw: String = uri.substr(7).uri_decode()
	if OS.get_name() == "Windows" and raw.length() >= 3 and raw[0] == "/" and raw[2] == ":":
		return raw.substr(1)
	return raw


## 启动常驻 clangd 进程并发送 LSP initialize 握手请求。
func start(workspace_root: String, compile_commands_dir: String = "") -> bool:
	stop()
	var bin_path: String = find_clangd_binary()
	if bin_path.is_empty():
		return false
	var args: PackedStringArray = PackedStringArray(["--background-index", "--pch-storage=memory", "--log=error"])
	if not compile_commands_dir.is_empty():
		args.append("--compile-commands-dir=" + compile_commands_dir)
	var proc: Dictionary = OS.execute_with_pipe(bin_path, args, false)
	_pid = int(proc.get("pid", -1))
	_stdio = proc.get("stdio", null) as FileAccess
	_stderr = proc.get("stderr", null) as FileAccess
	if _pid <= 0 or _stdio == null:
		stop()
		return false
	_should_stop = false
	_initialized = false
	_reader_thread = Thread.new()
	_reader_thread.start(_reader_loop)
	_init_request_id = _send_request("initialize", {
		"processId": OS.get_process_id(),
		"rootUri": abs_path_to_uri(workspace_root),
		"capabilities": {
			"textDocument": {
				"definition": {"linkSupport": false},
				"references": {},
				"callHierarchy": {"dynamicRegistration": false},
			}
		},
	}, _on_initialized_response)
	return true


## 发送关闭通知、安全回收后台读取线程并清理进程句柄。
func stop() -> void:
	if _stdio != null and _stdio.is_open() and _pid > 0:
		_send_request("shutdown", {}, Callable())
		_send_notification("exit", {})
	_should_stop = true
	if _reader_thread != null and _reader_thread.is_started():
		_reader_thread.wait_to_finish()
	_reader_thread = null
	if _stdio != null:
		_stdio.close()
	if _stderr != null:
		_stderr.close()
	_stdio = null
	_stderr = null
	if _pid > 0 and OS.is_process_running(_pid):
		OS.delay_msec(20)
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	_initialized = false
	_pending.clear()
	_doc_versions.clear()
	_mutex.lock()
	_rx_queue.clear()
	_mutex.unlock()


## 返回后台 clangd 进程是否仍在运行。
func is_running() -> bool:
	return _pid > 0 and OS.is_process_running(_pid) and _stdio != null and _stdio.is_open()


## 返回 LSP 握手是否已就绪，可用于发送文档与符号请求。
func is_ready() -> bool:
	return is_running() and _initialized


## 将最新 C/C++ 文档内容通过 didOpen 或 didChange 同步到 clangd。
func sync_document(abs_path: String, text: String) -> void:
	if not is_ready() or abs_path.is_empty():
		return
	var uri: String = abs_path_to_uri(abs_path)
	if not _doc_versions.has(uri):
		_doc_versions[uri] = 1
		var ext: String = abs_path.get_extension().to_lower()
		var lang_id: String = "c" if ext == "c" else "cpp"
		_send_notification("textDocument/didOpen", {
			"textDocument": {"uri": uri, "languageId": lang_id, "version": 1, "text": text}
		})
	else:
		var ver: int = int(_doc_versions[uri]) + 1
		_doc_versions[uri] = ver
		_send_notification("textDocument/didChange", {
			"textDocument": {"uri": uri, "version": ver},
			"contentChanges": [{"text": text}],
		})


## 异步查询指定行列符号的定义位置列表。
func request_definition(abs_path: String, line: int, col: int, callback: Callable) -> void:
	if not is_ready():
		if callback.is_valid():
			callback.call([])
		return
	_send_request("textDocument/definition", _make_text_pos_params(abs_path, line, col), func(res: Variant) -> void:
		var out: Array[Dictionary] = []
		if res is Array:
			for loc: Variant in res:
				if loc is Dictionary:
					out.append(_parse_location(loc as Dictionary))
		elif res is Dictionary and not (res as Dictionary).is_empty():
			out.append(_parse_location(res as Dictionary))
		if callback.is_valid():
			callback.call(out)
	)


## 异步查询指定行列符号的全部工程引用位置。
func request_references(abs_path: String, line: int, col: int, callback: Callable) -> void:
	if not is_ready():
		if callback.is_valid():
			callback.call([])
		return
	var params: Dictionary = _make_text_pos_params(abs_path, line, col)
	params["context"] = {"includeDeclaration": false}
	_send_request("textDocument/references", params, func(res: Variant) -> void:
		var out: Array[Dictionary] = []
		if res is Array:
			for loc: Variant in res:
				if loc is Dictionary:
					out.append(_parse_location(loc as Dictionary))
		if callback.is_valid():
			callback.call(out)
	)


## 异步查询指定位置符号的上下游调用层次，并统一回传给调用方。
func request_call_hierarchy(abs_path: String, line: int, col: int, callback: Callable) -> void:
	if not is_ready():
		if callback.is_valid():
			callback.call({"item": {}, "incoming": [], "outgoing": []})
		return
	_send_request("textDocument/prepareCallHierarchy", _make_text_pos_params(abs_path, line, col), func(prep: Variant) -> void:
		if not (prep is Array) or (prep as Array).is_empty():
			if callback.is_valid():
				callback.call({"item": {}, "incoming": [], "outgoing": []})
			return
		var item: Dictionary = (prep as Array)[0] as Dictionary
		var state: Dictionary = {"item": item, "incoming": [], "outgoing": [], "done": 0}
		var finish_part: Callable = func() -> void:
			state["done"] = int(state["done"]) + 1
			if int(state["done"]) >= 2 and callback.is_valid():
				callback.call(state)
		_send_request("callHierarchy/incomingCalls", {"item": item}, func(inc: Variant) -> void:
			if inc is Array:
				state["incoming"] = _parse_call_items(inc as Array, true)
			finish_part.call()
		)
		_send_request("callHierarchy/outgoingCalls", {"item": item}, func(out_res: Variant) -> void:
			if out_res is Array:
				state["outgoing"] = _parse_call_items(out_res as Array, false)
			finish_part.call()
		)
	)


## 在主线程排空响应队列并触发挂起的请求回调。
func poll_responses() -> void:
	var batch: Array[Dictionary] = []
	_mutex.lock()
	if not _rx_queue.is_empty():
		batch = _rx_queue.duplicate()
		_rx_queue.clear()
	_mutex.unlock()
	for msg: Dictionary in batch:
		if not msg.has("id"):
			continue
		var req_id: int = int(msg["id"])
		if not _pending.has(req_id):
			continue
		var cb: Callable = _pending[req_id] as Callable
		_pending.erase(req_id)
		if cb.is_valid():
			cb.call(msg.get("result", null))


## initialize 握手完成回调，自动回发 initialized 通知激活服务。
func _on_initialized_response(_result: Variant) -> void:
	_initialized = true
	_send_notification("initialized", {})


## 组装带文本坐标的标准 LSP 请求参数。
func _make_text_pos_params(abs_path: String, line: int, col: int) -> Dictionary:
	return {
		"textDocument": {"uri": abs_path_to_uri(abs_path)},
		"position": {"line": maxi(0, line), "character": maxi(0, col)},
	}


## 将 LSP Location 结构归一为编辑器跳转字典。
func _parse_location(loc: Dictionary) -> Dictionary:
	var uri: String = str(loc.get("uri", loc.get("targetUri", "")))
	var rng: Dictionary = loc.get("range", loc.get("targetSelectionRange", {})) as Dictionary
	var start: Dictionary = rng.get("start", {}) as Dictionary
	return {
		"path": uri_to_abs_path(uri),
		"line": int(start.get("line", 0)),
		"column": int(start.get("character", 0)),
	}


## 解析 CallHierarchyIncomingCall 或 CallHierarchyOutgoingCall 列表为标准条目。
func _parse_call_items(items: Array, is_incoming: bool) -> Array[Dictionary]:
	var parsed: Array[Dictionary] = []
	var key: String = "from" if is_incoming else "to"
	for raw: Variant in items:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw as Dictionary
		var target: Dictionary = entry.get(key, {}) as Dictionary
		var rng: Dictionary = target.get("selectionRange", target.get("range", {})) as Dictionary
		var start: Dictionary = rng.get("start", {}) as Dictionary
		parsed.append({
			"symbol": str(target.get("name", "")),
			"path": uri_to_abs_path(str(target.get("uri", ""))),
			"line": int(start.get("line", 0)),
			"column": int(start.get("character", 0)),
			"kind": "cpp_lsp_in" if is_incoming else "cpp_lsp_out",
		})
	return parsed


## 发送 JSON-RPC 请求包并返回分配的唯一请求 ID。
func _send_request(method: String, params: Dictionary, callback: Callable) -> int:
	if _stdio == null or not _stdio.is_open():
		return -1
	var req_id: int = _next_id
	_next_id += 1
	if callback.is_valid():
		_pending[req_id] = callback
	_write_lsp_frame({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
	return req_id


## 发送单向 JSON-RPC 通知包。
func _send_notification(method: String, params: Dictionary) -> void:
	if _stdio == null or not _stdio.is_open():
		return
	_write_lsp_frame({"jsonrpc": "2.0", "method": method, "params": params})


## 按 LSP Content-Length 帧协议编码并写入管道标准输入。
func _write_lsp_frame(payload: Dictionary) -> void:
	var body: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
	var header: PackedByteArray = ("Content-Length: %d\r\n\r\n" % body.size()).to_ascii_buffer()
	_mutex.lock()
	if _stdio != null and _stdio.is_open():
		_stdio.store_buffer(header)
		_stdio.store_buffer(body)
	_mutex.unlock()


## 后台管道读取循环，避免读取阻塞主线程并按字节精确拆帧。
func _reader_loop() -> void:
	var buf := PackedByteArray()
	while not _should_stop:
		if _stdio == null or not _stdio.is_open():
			break
		var avail: int = _stdio.get_length()
		if avail > 0:
			var chunk: PackedByteArray = _stdio.get_buffer(avail)
			if not chunk.is_empty():
				buf.append_array(chunk)
				_drain_frames(buf)
			continue
		if not OS.is_process_running(_pid):
			break
		OS.delay_msec(8)


## 从接收字节流中解析所有完整 JSON-RPC 帧并推入主线程队列。
func _drain_frames(buf: PackedByteArray) -> void:
	var queued: bool = false
	while true:
		var sep_idx: int = _find_subarray(buf, _HEADER_SEP)
		if sep_idx < 0:
			break
		var header_str: String = buf.slice(0, sep_idx).get_string_from_ascii()
		var content_len: int = _extract_content_length(header_str)
		var body_start: int = sep_idx + 4
		if content_len < 0:
			buf = buf.slice(body_start)
			continue
		if buf.size() < body_start + content_len:
			break
		var json_str: String = buf.slice(body_start, body_start + content_len).get_string_from_utf8()
		var rem: PackedByteArray = buf.slice(body_start + content_len)
		buf.clear()
		buf.append_array(rem)
		var parsed: Variant = JSON.parse_string(json_str)
		if parsed is Dictionary:
			_mutex.lock()
			_rx_queue.append(parsed as Dictionary)
			_mutex.unlock()
			queued = true
	if queued:
		call_deferred("poll_responses")


## 解析 LSP 报文头中的 Content-Length 数值。
func _extract_content_length(header_str: String) -> int:
	for line: String in header_str.split("\r\n", false):
		if line.to_lower().begins_with("content-length:"):
			return int(line.get_slice(":", 1).strip_edges())
	return -1


## 在 PackedByteArray 中搜索指定四字节分隔符起始下标。
func _find_subarray(haystack: PackedByteArray, needle: PackedByteArray) -> int:
	var limit: int = haystack.size() - needle.size()
	if limit < 0:
		return -1
	for i: int in range(limit + 1):
		if haystack[i] == needle[0] and haystack[i + 1] == needle[1] and haystack[i + 2] == needle[2] and haystack[i + 3] == needle[3]:
			return i
	return -1
