class_name ResumableTransferDriver
extends RefCounted

## 基于 HTTPClient 的通用流式原始字节与 Range 206 断点续传传输驱动。[br]
##
## [b]核心职责：[/b][br]
## 1. 负责底层 TCP/TLS 连接建立、分块字节流读取、静默超时检测与协作式取消响应；[br]
## 2. 严守协议无关边界，不含业务鉴权头注入、JSON 解析或上层清单验签逻辑。

#region Public Transfer APIs
## 拉取远端原始二进制字节流到内存缓冲区，不执行 JSON 解析且不自动附加业务鉴权头。
func fetch_raw_bytes_async(
	owner: Node,
	url: String,
	stall_timeout_msec: int,
	custom_headers: PackedStringArray,
	cancel_token: CancellationToken,
	is_aborted_cb: Callable
) -> Result:
	var parsed: Dictionary = _parse_url(url)
	if parsed.is_empty():
		return Result.err_ex(NetworkError.INVALID_URL, "Invalid URL: %s" % url, {"url": url}, false, null, FrameworkError.CATEGORY_PARAM)
	var client: HTTPClient = HTTPClient.new()
	var conn_res: Result = await _connect_and_request_async(
		owner, client, parsed, custom_headers, stall_timeout_msec, cancel_token, is_aborted_cb
	)
	if conn_res.is_err():
		client.close()
		return conn_res
	var code: int = client.get_response_code()
	if code < 200 or code >= 300:
		client.close()
		return _http_status_error(code, url)
	var body: PackedByteArray = PackedByteArray()
	var expected_len: int = client.get_response_body_length()
	var read_res: Result = await _read_body_to_buffer_async(
		owner, client, body, expected_len, stall_timeout_msec, cancel_token, is_aborted_cb
	)
	client.close()
	if read_res.is_err():
		return read_res
	return Result.ok(body)


## 发起单次支持 HTTP Range 206 追加写入的流式文件下载，断流、超时或取消时保留 part_path 残片供续传。
func download_file_resumable_async(
	owner: Node,
	url: String,
	part_path: String,
	expected_total_bytes: int,
	on_progress: Callable,
	stall_timeout_msec: int,
	custom_headers: PackedStringArray,
	cancel_token: CancellationToken,
	is_aborted_cb: Callable
) -> Result:
	var parsed: Dictionary = _parse_url(url)
	if parsed.is_empty():
		return Result.err_ex(NetworkError.INVALID_URL, "Invalid download URL: %s" % url, {"url": url}, false, null, FrameworkError.CATEGORY_PARAM)
	if part_path.strip_edges().is_empty():
		return Result.err_ex(NetworkError.INVALID_PARAM, "Resumable download part_path cannot be empty.", {"url": url}, false, null, FrameworkError.CATEGORY_PARAM)

	var resume_offset: int = maxi(0, SandboxFS.get_file_size(part_path)) if SandboxFS.file_exists(part_path) else 0
	var headers: PackedStringArray = PackedStringArray()
	headers.append_array(custom_headers)
	if resume_offset > 0:
		headers.append("Range: bytes=%d-" % resume_offset)

	var client: HTTPClient = HTTPClient.new()
	var conn_res: Result = await _connect_and_request_async(
		owner, client, parsed, headers, stall_timeout_msec, cancel_token, is_aborted_cb
	)
	if conn_res.is_err():
		client.close()
		return conn_res

	var code: int = client.get_response_code()
	if code == 416:
		client.close()
		# 偏移越界时删除失效残片，由调用方决定从 0 重试
		SandboxFS.remove_entry(part_path)
		return Result.err_ex(
			NetworkError.HTTP_CLIENT_ERROR,
			"HTTP 416 range not satisfiable for %s" % url,
			{"url": url, "status_code": 416},
			true,
			416,
			FrameworkError.CATEGORY_IO
		)
	if code != 200 and code != 206:
		client.close()
		return _http_status_error(code, url)

	var write_offset: int = resume_offset if code == 206 else 0
	var stream_res: Result = await _stream_body_to_part_async(
		owner, client, url, part_path, write_offset, expected_total_bytes, stall_timeout_msec, on_progress, cancel_token, is_aborted_cb
	)
	client.close()
	return stream_res
#endregion


#region Streaming & HTTPClient Transport
## 分块读取响应体直写磁盘，监控无字节静默超时与流提前截断。
func _stream_body_to_part_async(
	owner: Node,
	client: HTTPClient,
	url: String,
	part_path: String,
	write_offset: int,
	expected_total_bytes: int,
	stall_timeout_msec: int,
	on_progress: Callable,
	cancel_token: CancellationToken,
	is_aborted_cb: Callable
) -> Result:
	var dir_res: Result = SandboxFS.ensure_dir_exists(part_path.get_base_dir())
	if dir_res.is_err():
		return Result.err_ex(NetworkError.IO_ERROR, "Cannot create directory for %s" % part_path, {"path": part_path}, false, null, FrameworkError.CATEGORY_IO)
	var file: FileAccess = _open_part_file(part_path, write_offset)
	if file == null:
		return Result.err_ex(NetworkError.IO_ERROR, "Cannot open part file: %s" % part_path, {"path": part_path}, false, null, FrameworkError.CATEGORY_IO)

	var expected_resp_len: int = client.get_response_body_length()
	var received_in_resp: int = 0
	var last_rx_ms: int = Time.get_ticks_msec()
	var total_target: int = expected_total_bytes if expected_total_bytes > 0 else (write_offset + maxi(0, expected_resp_len))
	if on_progress.is_valid() and write_offset > 0:
		on_progress.call(write_offset, total_target)

	while true:
		if _is_cancelled(cancel_token, is_aborted_cb):
			file.flush()
			file.close()
			return Result.err_ex(NetworkError.CANCELLED, "Resumable download cancelled.", {"url": url}, false, null, FrameworkError.CATEGORY_CANCELLED)
		client.poll()
		var status: HTTPClient.Status = client.get_status()
		if status == HTTPClient.STATUS_BODY:
			var chunk: PackedByteArray = client.read_response_body_chunk()
			if not chunk.is_empty():
				file.store_buffer(chunk)
				received_in_resp += chunk.size()
				last_rx_ms = Time.get_ticks_msec()
				if on_progress.is_valid():
					on_progress.call(write_offset + received_in_resp, total_target)
				continue
			if _is_stalled(last_rx_ms, stall_timeout_msec):
				file.flush()
				file.close()
				return Result.err_ex(NetworkError.TIMEOUT, "Download stalled for %s" % url, {"url": url}, true, null, FrameworkError.CATEGORY_TIMEOUT)
			await _yield_frame_async(owner)
			continue
		break

	file.flush()
	file.close()
	# 远端提前断流时保留已写入的 .part 残片并返回可重试传输错误
	if expected_resp_len > 0 and received_in_resp < expected_resp_len:
		return Result.err_ex(
			NetworkError.TRANSPORT_ERROR,
			"Incomplete stream for %s: got %d of %d bytes." % [url, received_in_resp, expected_resp_len],
			{"url": url, "received": received_in_resp, "expected": expected_resp_len},
			true,
			null,
			FrameworkError.CATEGORY_IO
		)
	return Result.ok(part_path)


## 建立 TCP 或 TLS 连接、发送 GET 请求并等待响应头就绪。
func _connect_and_request_async(
	owner: Node,
	client: HTTPClient,
	parsed: Dictionary,
	headers: PackedStringArray,
	stall_timeout_msec: int,
	cancel_token: CancellationToken,
	is_aborted_cb: Callable
) -> Result:
	var host: String = str(parsed["host"])
	var port: int = int(parsed["port"])
	var use_tls: bool = bool(parsed["tls"])
	var err: Error = client.connect_to_host(host, port, TLSOptions.client() if use_tls else null)
	if err != OK:
		return Result.err_ex(NetworkError.REQUEST_START_FAILED, "Failed to initiate connection to %s:%d" % [host, port], {"host": host, "port": port}, true, err, FrameworkError.CATEGORY_IO)

	var start_ms: int = Time.get_ticks_msec()
	while true:
		if _is_cancelled(cancel_token, is_aborted_cb):
			return Result.err_ex(NetworkError.CANCELLED, "Request cancelled.", {}, false, null, FrameworkError.CATEGORY_CANCELLED)
		client.poll()
		var st: HTTPClient.Status = client.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			break
		if st != HTTPClient.STATUS_RESOLVING and st != HTTPClient.STATUS_CONNECTING:
			return Result.err_ex(NetworkError.TRANSPORT_ERROR, "Connection failed with status %d" % st, {"status": st}, true, st, FrameworkError.CATEGORY_IO)
		if _is_stalled(start_ms, stall_timeout_msec):
			return Result.err_ex(NetworkError.TIMEOUT, "Connection timed out to %s:%d" % [host, port], {"host": host, "port": port}, true, null, FrameworkError.CATEGORY_TIMEOUT)
		await _yield_frame_async(owner)

	var req_err: Error = client.request(HTTPClient.METHOD_GET, str(parsed["path"]), headers)
	if req_err != OK:
		return Result.err_ex(NetworkError.REQUEST_START_FAILED, "HTTP GET request dispatch failed.", {}, true, req_err, FrameworkError.CATEGORY_IO)

	start_ms = Time.get_ticks_msec()
	while true:
		if _is_cancelled(cancel_token, is_aborted_cb):
			return Result.err_ex(NetworkError.CANCELLED, "Request cancelled.", {}, false, null, FrameworkError.CATEGORY_CANCELLED)
		client.poll()
		var st: HTTPClient.Status = client.get_status()
		if client.has_response():
			return Result.ok()
		if st != HTTPClient.STATUS_REQUESTING and st != HTTPClient.STATUS_CONNECTED:
			return Result.err_ex(NetworkError.TRANSPORT_ERROR, "Response wait failed with status %d" % st, {"status": st}, true, st, FrameworkError.CATEGORY_IO)
		if _is_stalled(start_ms, stall_timeout_msec):
			return Result.err_ex(NetworkError.TIMEOUT, "Response header timed out.", {}, true, null, FrameworkError.CATEGORY_TIMEOUT)
		await _yield_frame_async(owner)
	return Result.ok()


func _read_body_to_buffer_async(
	owner: Node,
	client: HTTPClient,
	out_buf: PackedByteArray,
	expected_len: int,
	stall_timeout_msec: int,
	cancel_token: CancellationToken,
	is_aborted_cb: Callable
) -> Result:
	var last_rx_ms: int = Time.get_ticks_msec()
	while true:
		if _is_cancelled(cancel_token, is_aborted_cb):
			return Result.err_ex(NetworkError.CANCELLED, "Body read cancelled.", {}, false, null, FrameworkError.CATEGORY_CANCELLED)
		client.poll()
		if client.get_status() == HTTPClient.STATUS_BODY:
			var chunk: PackedByteArray = client.read_response_body_chunk()
			if not chunk.is_empty():
				out_buf.append_array(chunk)
				last_rx_ms = Time.get_ticks_msec()
				continue
			if _is_stalled(last_rx_ms, stall_timeout_msec):
				return Result.err_ex(NetworkError.TIMEOUT, "Body read stalled.", {}, true, null, FrameworkError.CATEGORY_TIMEOUT)
			await _yield_frame_async(owner)
			continue
		break
	if expected_len > 0 and out_buf.size() < expected_len:
		return Result.err_ex(NetworkError.TRANSPORT_ERROR, "Truncated HTTP response body.", {"received": out_buf.size(), "expected": expected_len}, true, null, FrameworkError.CATEGORY_IO)
	return Result.ok()
#endregion


#region Static Helpers
static func _open_part_file(part_path: String, write_offset: int) -> FileAccess:
	if write_offset > 0 and SandboxFS.file_exists(part_path):
		var rw: FileAccess = FileAccess.open(part_path, FileAccess.READ_WRITE)
		if rw != null:
			rw.seek(write_offset)
		return rw
	return FileAccess.open(part_path, FileAccess.WRITE)


static func _parse_url(url: String) -> Dictionary:
	var trimmed: String = url.strip_edges()
	var tls: bool = false
	var rest: String = ""
	if trimmed.begins_with("https://"):
		tls = true
		rest = trimmed.substr(8)
	elif trimmed.begins_with("http://"):
		tls = false
		rest = trimmed.substr(7)
	else:
		return {}
	var slash_idx: int = rest.find("/")
	var authority: String = rest if slash_idx == -1 else rest.substr(0, slash_idx)
	var path: String = "/" if slash_idx == -1 else rest.substr(slash_idx)
	if authority.is_empty():
		return {}
	var host: String = authority
	var port: int = 443 if tls else 80
	var colon_idx: int = authority.rfind(":")
	if colon_idx != -1:
		host = authority.substr(0, colon_idx)
		port = int(authority.substr(colon_idx + 1))
	if host.is_empty() or port <= 0:
		return {}
	return {"host": host, "port": port, "path": path, "tls": tls}


static func _http_status_error(status_code: int, url: String) -> Result:
	var code_str: String = NetworkError.HTTP_CLIENT_ERROR
	var retryable: bool = false
	var category: StringName = FrameworkError.CATEGORY_IO
	if status_code == 401:
		code_str = NetworkError.HTTP_UNAUTHORIZED
	elif status_code == 429:
		code_str = NetworkError.HTTP_RATE_LIMITED
		retryable = true
	elif status_code == 408:
		code_str = NetworkError.TIMEOUT
		retryable = true
		category = FrameworkError.CATEGORY_TIMEOUT
	elif status_code >= 500:
		code_str = NetworkError.HTTP_SERVER_ERROR
		retryable = true
	return Result.err_ex(code_str, "HTTP %d for %s" % [status_code, url], {"url": url, "status_code": status_code}, retryable, status_code, category)


static func _is_cancelled(token: CancellationToken, is_aborted_cb: Callable) -> bool:
	if token != null and token.is_cancelled():
		return true
	if is_aborted_cb.is_valid() and bool(is_aborted_cb.call()):
		return true
	return false


static func _is_stalled(last_rx_ms: int, timeout_msec: int) -> bool:
	return timeout_msec > 0 and (Time.get_ticks_msec() - last_rx_ms) >= timeout_msec


static func _yield_frame_async(owner: Node) -> void:
	if owner != null and is_instance_valid(owner) and owner.is_inside_tree():
		await owner.get_tree().process_frame
	else:
		OS.delay_msec(1)
#endregion
