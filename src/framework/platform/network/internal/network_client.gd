class_name NetworkClient
extends BaseNetworkClient

## HTTP 网络通信客户端实现（对外门面为 [code]App.net[/code]）。[br]
##
## 核心职责：[br]
## 1. [b]配置与鉴权中心[/b]：管理 [code]base_url[/code]、全局默认 Header、Bearer Token 以及 401 鉴权刷新拦截器；[br]
## 2. [b]有界并发请求调度[/b]：委托 [RequestQueue] 执行 `GET`/`POST`/`PUT`/`DELETE` 请求，支持 URL Query 编码、带抖动指数退避重试与协作式取消；[br]
## 3. [b]事务级原子文件传输[/b]：支持 `multipart/form-data` 二进制上传，以及先写 `.tmp` 临时文件、校验 2xx 状态码与 MD5 完整性后再通过 [method FileIO.rename_file] 原子落盘的流式下载；[br]
## 4. [b]优雅退出与取消守卫[/b]：响应 [method shutdown_async] 与 [method dispose]，退出时主动中止所有进行中的请求与传输并清理 `.tmp` 残卷。

signal _transfer_changed

#region Module Dependency Manifest
const MODULE_ID: StringName = &"net"
const REQUIRED_MODULES: Array[StringName] = []
const OPTIONAL_MODULES: Array[StringName] = [&"logger"]
#endregion

#region Configurable Budgets & Defaults
## 单次普通请求默认超时（秒）
var request_timeout: float = 5.0
## 网络层失败或 5xx 时的默认最大重试次数（不含首次）
var max_retries: int = 2
## 指数退避默认基数（秒）
var retry_backoff_base: float = 0.3
#endregion

#region Internal State
var _logger: BaseFrameworkLogger
var _queue: RequestQueue

var _base_url: String = ""
var _auth_token: String = ""
var _default_headers: Dictionary = {}
var _unauthorized_handler: Callable = Callable()
var _signing_secret: String = ""
var _timestamp_ms_getter: Callable = Callable()

var _active_transfers: Dictionary = {} ## int (transfer_id) -> Dictionary {hr, timer, tmp_path}
var _next_transfer_id: int = 0
var _transfer_epoch: int = 0
var _resumable_driver: ResumableTransferDriver = ResumableTransferDriver.new()
var _disposed: bool = false
#endregion


#region Lifecycle
func _init(logger: BaseFrameworkLogger = null) -> void:
	_logger = logger
	_queue = RequestQueue.new(self, _logger)


func initialize() -> Result:
	_disposed = false
	return Result.ok()


func shutdown_async() -> Result:
	cancel_all("NetworkClient shutting down.")
	return Result.ok()


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	_abort_all_transfers("NetworkClient disposed.")
	if _queue != null:
		_queue.dispose()


func _exit_tree() -> void:
	dispose()


func set_logger(logger: BaseFrameworkLogger) -> void:
	_logger = logger
	if _queue != null:
		_queue.set_logger(logger)
#endregion


#region Configuration & Authentication
func set_base_url(base_url: String) -> void:
	_base_url = base_url.strip_edges().trim_suffix("/")


func get_base_url() -> String:
	return _base_url


func has_base_url() -> bool:
	return not _base_url.is_empty()


func set_auth_token(token: String) -> void:
	_auth_token = token.strip_edges()


func get_auth_token() -> String:
	return _auth_token


func clear_auth_token() -> void:
	_auth_token = ""


func set_default_header(key: String, value: String) -> void:
	var clean_key := key.strip_edges()
	if clean_key.is_empty():
		return
	var clean_val := value.strip_edges()
	if clean_val.is_empty():
		_default_headers.erase(clean_key)
	else:
		_default_headers[clean_key] = clean_val


func remove_default_header(key: String) -> void:
	_default_headers.erase(key.strip_edges())


func clear_default_headers() -> void:
	_default_headers.clear()


func set_request_signing(secret: String, timestamp_ms_getter: Callable = Callable()) -> void:
	_signing_secret = secret.strip_edges()
	_timestamp_ms_getter = timestamp_ms_getter


func clear_request_signing() -> void:
	_signing_secret = ""
	_timestamp_ms_getter = Callable()


func set_unauthorized_handler(handler: Callable) -> void:
	_unauthorized_handler = handler


func clear_unauthorized_handler() -> void:
	_unauthorized_handler = Callable()
#endregion


#region HTTP Requests
func request_async(request: NetworkRequest) -> Result:
	return await _queue.execute(
		request,
		_base_url,
		get_auth_token,
		_default_headers,
		_unauthorized_handler,
		set_auth_token,
		_signing_secret,
		_timestamp_ms_getter
	)


func http_get_async(
	url: String,
	params: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result:
	var req := NetworkRequest.new(url, "GET", {}, custom_headers).with_query(params)
	req.timeout = request_timeout
	req.max_retries = max_retries
	req.retry_backoff_base = retry_backoff_base
	req.cancel_token = cancel_token
	return await request_async(req)


func http_post_async(
	url: String,
	body: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result:
	var req := NetworkRequest.new(url, "POST", body, custom_headers)
	req.timeout = request_timeout
	req.max_retries = max_retries
	req.retry_backoff_base = retry_backoff_base
	req.cancel_token = cancel_token
	return await request_async(req)


func http_put_async(
	url: String,
	body: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result:
	var req := NetworkRequest.new(url, "PUT", body, custom_headers)
	req.timeout = request_timeout
	req.max_retries = max_retries
	req.retry_backoff_base = retry_backoff_base
	req.cancel_token = cancel_token
	return await request_async(req)


func http_delete_async(
	url: String,
	params: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result:
	var req := NetworkRequest.new(url, "DELETE", {}, custom_headers).with_query(params)
	req.timeout = request_timeout
	req.max_retries = max_retries
	req.retry_backoff_base = retry_backoff_base
	req.cancel_token = cancel_token
	return await request_async(req)


func http_bytes_async(
	url: String,
	stall_timeout_msec: int = 15000,
	custom_headers: PackedStringArray = [],
	include_auth: bool = false,
	cancel_token: CancellationToken = null
) -> Result:
	if _disposed:
		return Result.err_ex(NetworkError.CLIENT_DISPOSED, "HTTP bytes fetch aborted: NetworkClient is disposed.", {}, false, null, FrameworkError.CATEGORY_STATE)
	var resolved_url: String = RequestQueue.resolve_url(_base_url, url)
	var headers: PackedStringArray = _build_transfer_headers(custom_headers, include_auth)
	var launch_epoch: int = _transfer_epoch
	var is_aborted: Callable = func() -> bool:
		return _disposed or launch_epoch != _transfer_epoch
	return await _resumable_driver.fetch_raw_bytes_async(
		self, resolved_url, stall_timeout_msec, headers, cancel_token, is_aborted
	)
#endregion


#region File Transfer
func download_async(task: NetworkDownload) -> Result:
	if _disposed:
		return Result.err_ex(NetworkError.CLIENT_DISPOSED, "Download aborted: NetworkClient is disposed.", {}, false, null, FrameworkError.CATEGORY_STATE)
	if task == null:
		return Result.err_ex(NetworkError.INVALID_PARAM, "Download failed: NetworkDownload task cannot be null.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	if task.resumable:
		var resolved_url: String = RequestQueue.resolve_url(_base_url, task.url)
		var headers: PackedStringArray = _build_transfer_headers(task.headers, task.include_auth)
		var launch_epoch: int = _transfer_epoch
		var is_aborted: Callable = func() -> bool:
			return _disposed or launch_epoch != _transfer_epoch
		var dl_res: Result = await _resumable_driver.download_file_resumable_async(
			self,
			resolved_url,
			task.save_path,
			task.expected_total_bytes,
			task.on_progress,
			task.stall_timeout_msec,
			headers,
			task.cancel_token,
			is_aborted
		)
		if dl_res.is_err():
			return dl_res
		return _verify_optional_hashes(task.save_path, task, resolved_url)
	return await _download_file_internal_async(task)


func upload_async(task: NetworkUpload) -> Result:
	if _disposed:
		return Result.err_ex(NetworkError.CLIENT_DISPOSED, "Upload aborted: NetworkClient is disposed.", {}, false, null, FrameworkError.CATEGORY_STATE)
	if task == null:
		return Result.err_ex(NetworkError.INVALID_PARAM, "Upload failed: NetworkUpload task cannot be null.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	return await _upload_file_internal_async(task)
#endregion


#region Diagnostics & Cancellation
func cancel_all(reason: String = "All network transfers cancelled.") -> void:
	_abort_all_transfers(reason)
	if _queue != null:
		_queue.cancel_all(reason)


func get_diagnostics() -> Dictionary:
	var queue_diag := _queue.get_diagnostics() if _queue != null else {}
	return {
		"base_url": _base_url,
		"has_auth_token": not _auth_token.is_empty(),
		"has_request_signing": not _signing_secret.is_empty(),
		"default_header_count": _default_headers.size(),
		"has_unauthorized_handler": _unauthorized_handler.is_valid(),
		"active_transfers": _active_transfers.size(),
		"queue": queue_diag,
	}
#endregion


#region Internal Atomic Download, Upload & Transfer Helpers
func _build_transfer_headers(custom_headers: PackedStringArray, include_auth: bool) -> PackedStringArray:
	if include_auth:
		return RequestQueue.build_headers(_default_headers, custom_headers, _auth_token, false)
	return custom_headers.duplicate()


func _verify_optional_hashes(file_path: String, task: NetworkDownload, resolved_url: String) -> Result:
	if not task.expected_md5.is_empty():
		var md5_res := FileIO.verify_md5(file_path, task.expected_md5)
		if md5_res.is_err():
			return Result.err_ex(
				NetworkError.HASH_MISMATCH,
				"Download MD5 mismatch for '%s': %s" % [file_path, md5_res.error_message()],
				{"url": resolved_url, "save_path": file_path, "expected_md5": task.expected_md5},
				true,
				md5_res.error,
				FrameworkError.CATEGORY_VALIDATION
			)
	if not task.expected_sha256.is_empty():
		var sha_res := FileIO.sha256(file_path)
		if sha_res.is_err() or str(sha_res.value).to_lower() != task.expected_sha256.to_lower():
			return Result.err_ex(
				NetworkError.HASH_MISMATCH,
				"Download SHA-256 mismatch for '%s'." % file_path,
				{"url": resolved_url, "save_path": file_path, "expected_sha256": task.expected_sha256},
				true,
				null,
				FrameworkError.CATEGORY_VALIDATION
			)
	return Result.ok(file_path)


## 执行标准 multipart/form-data 文件异步上传。
func _upload_file_internal_async(task: NetworkUpload) -> Result:
	if task.file_bytes.is_empty():
		return Result.err_ex(NetworkError.INVALID_PARAM, "Upload failed: file_bytes cannot be empty.", {"url": task.url, "filename": task.filename}, false, null, FrameworkError.CATEGORY_PARAM)

	var url_res := _resolve_transfer_url(task.url, "Upload", {"url": task.url})
	if url_res.is_err():
		return url_res
	var resolved_url := str(url_res.value)

	if task.cancel_token != null and task.cancel_token.is_cancelled():
		return Result.err_ex(NetworkError.CANCELLED, "Upload cancelled before start: %s" % task.cancel_token.get_reason(), {"url": resolved_url}, false, null, FrameworkError.CATEGORY_CANCELLED)

	var safe_filename := task.filename.strip_edges() if not task.filename.strip_edges().is_empty() else "upload.bin"
	var boundary := "----GodotFormBoundary%d_%d" % [Time.get_ticks_msec(), _next_transfer_id]
	var body := _build_multipart_body(task, safe_filename, boundary)
	var headers := _build_multipart_headers(task.headers, boundary, body.size())

	_next_transfer_id += 1
	var transfer_id := _next_transfer_id
	var launch_epoch := _transfer_epoch
	var hr := HTTPRequest.new()
	hr.timeout = maxf(0.0, task.timeout_sec)
	NodeTree.mount_required(hr, self, "HTTPUpload_%d" % transfer_id)
	_active_transfers[transfer_id] = {"hr": hr, "timer": null, "tmp_path": ""}

	var err := hr.request_raw(resolved_url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		_cleanup_transfer(transfer_id, false)
		return Result.err_ex(NetworkError.REQUEST_START_FAILED, "Upload failed: could not start request err=%d." % err, {"url": resolved_url, "engine_error": err}, true, err, FrameworkError.CATEGORY_IO)

	var wait_res := await _await_transfer_async(hr, task.cancel_token, launch_epoch)
	_cleanup_transfer(transfer_id, false)
	if wait_res["cancelled"]:
		return Result.err_ex(NetworkError.CANCELLED, "Upload cancelled: %s" % str(wait_res["reason"]), {"url": resolved_url}, false, null, FrameworkError.CATEGORY_CANCELLED)

	return _parse_upload_response(wait_res["response"] as Array, resolved_url, safe_filename)


## 执行原子临时文件下载、可选摘要校验与原子落盘重命名。
func _download_file_internal_async(task: NetworkDownload) -> Result:
	var clean_save_path := task.save_path.strip_edges()
	if clean_save_path.is_empty():
		return Result.err_ex(NetworkError.INVALID_PARAM, "Download failed: save_path cannot be empty.", {"url": task.url}, false, null, FrameworkError.CATEGORY_PARAM)

	var url_res := _resolve_transfer_url(task.url, "Download", {"url": task.url, "save_path": clean_save_path})
	if url_res.is_err():
		return url_res
	var resolved_url := str(url_res.value)

	if task.cancel_token != null and task.cancel_token.is_cancelled():
		return Result.err_ex(NetworkError.CANCELLED, "Download cancelled before start: %s" % task.cancel_token.get_reason(), {"url": resolved_url, "save_path": clean_save_path}, false, null, FrameworkError.CATEGORY_CANCELLED)

	var dir_res := SandboxFS.ensure_dir_exists(clean_save_path.get_base_dir())
	if dir_res.is_err():
		return Result.err_ex(NetworkError.IO_ERROR, "Download failed: cannot create parent directory for '%s': %s" % [clean_save_path, dir_res.error_message()], {"url": resolved_url, "save_path": clean_save_path}, false, dir_res.error, FrameworkError.CATEGORY_IO)

	_next_transfer_id += 1
	var transfer_id := _next_transfer_id
	var launch_epoch := _transfer_epoch
	var tmp_path := "%s.%d%s" % [clean_save_path, transfer_id, FileIO.TMP_SUFFIX]
	var hr := _create_download_request(transfer_id, tmp_path)
	var timer := _start_download_progress_timer(transfer_id, hr, task.on_progress)
	_active_transfers[transfer_id] = {"hr": hr, "timer": timer, "tmp_path": tmp_path}

	var headers := _build_transfer_headers(task.headers, task.include_auth)
	var start_err := hr.request(resolved_url, headers, HTTPClient.METHOD_GET)
	if start_err != OK:
		_cleanup_transfer(transfer_id, true)
		return Result.err_ex(NetworkError.REQUEST_START_FAILED, "Download failed: could not start HTTPRequest err=%d." % start_err, {"url": resolved_url, "save_path": clean_save_path, "engine_error": start_err}, true, start_err, FrameworkError.CATEGORY_IO)

	var wait_res := await _await_transfer_async(hr, task.cancel_token, launch_epoch)
	var final_downloaded := hr.get_downloaded_bytes() if is_instance_valid(hr) else 0
	var final_total := hr.get_body_size() if is_instance_valid(hr) else 0
	_cleanup_transfer(transfer_id, false)

	if wait_res["cancelled"]:
		SandboxFS.remove_entry(tmp_path)
		return Result.err_ex(NetworkError.CANCELLED, "Download cancelled: %s" % str(wait_res["reason"]), {"url": resolved_url, "save_path": clean_save_path}, false, null, FrameworkError.CATEGORY_CANCELLED)

	return _finalize_download_response(wait_res["response"] as Array, task, tmp_path, clean_save_path, resolved_url, final_downloaded, final_total)


## 解析并校验文件传输目标 URL 协议合法性。
func _resolve_transfer_url(raw_url: String, label: String, extra_ctx: Dictionary) -> Result:
	var resolved_url := RequestQueue.resolve_url(_base_url, raw_url)
	if resolved_url.is_empty() or not (resolved_url.begins_with("http://") or resolved_url.begins_with("https://")):
		return Result.err_ex(NetworkError.INVALID_URL, "%s failed: invalid URL '%s'." % [label, raw_url], extra_ctx, false, null, FrameworkError.CATEGORY_PARAM)
	return Result.ok(resolved_url)


## 组装 multipart/form-data 原始字节请求体。
static func _build_multipart_body(task: NetworkUpload, safe_filename: String, boundary: String) -> PackedByteArray:
	var safe_field := task.field_name.strip_edges() if not task.field_name.strip_edges().is_empty() else "file"
	var safe_mime := task.mime_type.strip_edges() if not task.mime_type.strip_edges().is_empty() else "application/octet-stream"
	var crlf := "\r\n"
	var body := PackedByteArray()
	var part_header := (
		"--%s%sContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"%sContent-Type: %s%s%s"
	) % [boundary, crlf, safe_field, safe_filename, crlf, safe_mime, crlf, crlf]
	body.append_array(part_header.to_utf8_buffer())
	body.append_array(task.file_bytes)
	body.append_array(crlf.to_utf8_buffer())
	body.append_array(("--%s--%s" % [boundary, crlf]).to_utf8_buffer())
	return body


## 构建 multipart 上传请求头并注入全局鉴权头。
func _build_multipart_headers(task_headers: PackedStringArray, boundary: String, body_size: int) -> PackedStringArray:
	var multipart_headers := PackedStringArray([
		"Content-Type: multipart/form-data; boundary=%s" % boundary,
		"Content-Length: %d" % body_size,
	])
	multipart_headers.append_array(task_headers)
	return RequestQueue.build_headers(_default_headers, multipart_headers, _auth_token, false)


## 解析上传 HTTP 响应状态与可选 JSON 响应体。
static func _parse_upload_response(response: Array, resolved_url: String, safe_filename: String) -> Result:
	var result_code: int = response[0]
	var status_code: int = response[1]
	var resp_body: PackedByteArray = response[3]
	var ctx := {"url": resolved_url, "filename": safe_filename, "result_code": result_code, "status_code": status_code}

	if result_code != HTTPRequest.RESULT_SUCCESS:
		var code_str := NetworkError.TIMEOUT if result_code == HTTPRequest.RESULT_TIMEOUT else NetworkError.TRANSPORT_ERROR
		var cat := FrameworkError.CATEGORY_TIMEOUT if result_code == HTTPRequest.RESULT_TIMEOUT else FrameworkError.CATEGORY_IO
		return Result.err_ex(code_str, "Upload failed: transport error %d HTTP %d." % [result_code, status_code], ctx, true, result_code, cat)

	if status_code < 200 or status_code >= 300:
		return Result.err_ex(_classify_http_error(status_code), "Upload failed: HTTP %d." % status_code, ctx, status_code >= 500 or status_code == 429, status_code, FrameworkError.CATEGORY_IO)

	if resp_body.is_empty() or status_code == 204:
		return Result.ok({})
	var text := resp_body.get_string_from_utf8().strip_edges()
	if text.is_empty():
		return Result.ok({})

	var json := JSON.new()
	if json.parse(text) != OK:
		return Result.err_ex(NetworkError.PARSE_ERROR, "Upload succeeded HTTP %d but response is not valid JSON." % status_code, ctx, false, null, FrameworkError.CATEGORY_VALIDATION)
	return Result.ok(json.data)


## 创建并挂载独立文件下载 HTTPRequest 节点。
func _create_download_request(transfer_id: int, tmp_path: String) -> HTTPRequest:
	var hr := HTTPRequest.new()
	hr.timeout = 0.0
	hr.use_threads = true
	hr.download_file = tmp_path
	NodeTree.mount_required(hr, self, "HTTPDownload_%d" % transfer_id)
	return hr


## 按需创建并启动下载进度采样计时器。
func _start_download_progress_timer(transfer_id: int, hr: HTTPRequest, on_progress: Callable) -> Timer:
	if not on_progress.is_valid():
		return null
	var timer := Timer.new()
	timer.wait_time = 0.2
	timer.autostart = true
	timer.one_shot = false
	NodeTree.mount_required(timer, self, "HTTPDownloadTimer_%d" % transfer_id)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(hr) and on_progress.is_valid():
			on_progress.call(hr.get_downloaded_bytes(), hr.get_body_size())
	)
	return timer


## 校验下载响应状态、摘要完整性并将临时文件原子重命名为最终目标路径。
func _finalize_download_response(
	response: Array,
	task: NetworkDownload,
	tmp_path: String,
	clean_save_path: String,
	resolved_url: String,
	final_downloaded: int,
	final_total: int
) -> Result:
	var result_code: int = response[0]
	var status_code: int = response[1]
	var ctx := {"url": resolved_url, "save_path": clean_save_path, "result_code": result_code, "status_code": status_code}

	if result_code != HTTPRequest.RESULT_SUCCESS:
		SandboxFS.remove_entry(tmp_path)
		var code_str := NetworkError.TIMEOUT if result_code == HTTPRequest.RESULT_TIMEOUT else NetworkError.TRANSPORT_ERROR
		var cat := FrameworkError.CATEGORY_TIMEOUT if result_code == HTTPRequest.RESULT_TIMEOUT else FrameworkError.CATEGORY_IO
		return Result.err_ex(code_str, "Download failed: transport error %d HTTP %d." % [result_code, status_code], ctx, true, result_code, cat)

	if status_code < 200 or status_code >= 300:
		SandboxFS.remove_entry(tmp_path)
		return Result.err_ex(_classify_http_error(status_code), "Download failed: HTTP %d for '%s'." % [status_code, resolved_url], ctx, status_code >= 500 or status_code == 429, status_code, FrameworkError.CATEGORY_IO)

	if task.on_progress.is_valid():
		var downloaded := final_downloaded if final_downloaded > 0 else maxi(0, SandboxFS.get_file_size(tmp_path))
		task.on_progress.call(downloaded, maxi(downloaded, final_total))

	var hash_check: Result = _verify_optional_hashes(tmp_path, task, resolved_url)
	if hash_check.is_err():
		SandboxFS.remove_entry(tmp_path)
		return hash_check

	var rename_res := SandboxFS.rename_entry(tmp_path, clean_save_path)
	if rename_res.is_err():
		SandboxFS.remove_entry(tmp_path)
		return Result.err_ex(NetworkError.IO_ERROR, "Download failed: atomic rename from '%s' to '%s' failed: %s" % [tmp_path, clean_save_path, rename_res.error_message()], ctx, false, rename_res.error, FrameworkError.CATEGORY_IO)
	return Result.ok(clean_save_path)


## 挂起等待传输完成或协作式取消信号，退出时自动解绑全部监听器。
func _await_transfer_async(hr: HTTPRequest, cancel_token: CancellationToken, launch_epoch: int) -> Dictionary:
	var state := {
		"done": false,
		"cancelled": false,
		"reason": "",
		"response": [],
	}

	var on_completed := func(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
		if state["done"]:
			return
		state["done"] = true
		state["response"] = [result, response_code, headers, body]
		_transfer_changed.emit()

	hr.request_completed.connect(on_completed)

	var on_token_cancelled := Callable()
	if cancel_token != null:
		on_token_cancelled = func(reason: String) -> void:
			if state["done"]:
				return
			state["done"] = true
			state["cancelled"] = true
			state["reason"] = reason
			if is_instance_valid(hr):
				hr.cancel_request()
			_transfer_changed.emit()
		cancel_token.cancelled.connect(on_token_cancelled)

	while not state["done"] and not _disposed and launch_epoch == _transfer_epoch:
		if cancel_token != null and cancel_token.is_cancelled():
			state["cancelled"] = true
			state["reason"] = cancel_token.get_reason()
			if is_instance_valid(hr):
				hr.cancel_request()
			break
		await _transfer_changed

	if is_instance_valid(hr) and hr.request_completed.is_connected(on_completed):
		hr.request_completed.disconnect(on_completed)
	if cancel_token != null and on_token_cancelled.is_valid() and cancel_token.cancelled.is_connected(on_token_cancelled):
		cancel_token.cancelled.disconnect(on_token_cancelled)

	if _disposed or launch_epoch != _transfer_epoch:
		state["cancelled"] = true
		if state["reason"].is_empty():
			state["reason"] = "Transfer aborted by client cancellation or shutdown."

	return state


func _cleanup_transfer(transfer_id: int, remove_tmp: bool) -> void:
	if not _active_transfers.has(transfer_id):
		return
	var entry: Dictionary = _active_transfers[transfer_id]
	_active_transfers.erase(transfer_id)

	var timer: Variant = entry.get("timer")
	if is_instance_valid(timer):
		(timer as Timer).stop()
		NodeTree.safe_free(timer)

	var hr: Variant = entry.get("hr")
	if is_instance_valid(hr):
		(hr as HTTPRequest).cancel_request()
		(hr as HTTPRequest).download_file = ""
		NodeTree.safe_free(hr)

	var tmp_path: String = entry.get("tmp_path", "")
	if remove_tmp and not tmp_path.is_empty():
		SandboxFS.remove_entry(tmp_path)


func _abort_all_transfers(reason: String) -> void:
	_transfer_epoch += 1
	var ids := _active_transfers.keys()
	for transfer_id in ids:
		_cleanup_transfer(transfer_id, true)
	_transfer_changed.emit()
	if _logger != null and not ids.is_empty():
		_logger.info("Network", "Aborted %d active file transfers: %s" % [ids.size(), reason])


static func _classify_http_error(status_code: int) -> String:
	if status_code == 401:
		return NetworkError.HTTP_UNAUTHORIZED
	if status_code == 429:
		return NetworkError.HTTP_RATE_LIMITED
	if status_code == 408:
		return NetworkError.TIMEOUT
	if status_code >= 500:
		return NetworkError.HTTP_SERVER_ERROR
	return NetworkError.HTTP_CLIENT_ERROR
#endregion
