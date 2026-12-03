class_name PatchResumableDownloader
extends RefCounted

## 热更新分包批次下载调度器，持有网络门面与沙盒存储依赖，统一编排有界并发队列、
## 进度聚合、镜像快速故障切流、指数退避重试与 SHA-256 及包头双重验签。

#region Inner Types
## 批次下载协程间共享的强类型上下文，替代匿名闭包数组并支持信号驱动等待。
class _BatchContext extends RefCounted:
	signal worker_finished

	var packs: Array[PatchPackEntry] = []
	var mirrors: PackedStringArray = PackedStringArray()
	var config: PatchConfig = null
	var on_progress: Callable = Callable()
	var token: CancellationToken = null

	var total_bytes: int = 0
	var next_index: int = 0
	var active_workers: int = 0
	var first_error: Result = null
	var downloaded_ids: PackedStringArray = PackedStringArray()
	var per_pack_bytes: Dictionary = {}

	func take_next() -> PatchPackEntry:
		if first_error != null or next_index >= packs.size():
			return null
		var entry: PatchPackEntry = packs[next_index]
		next_index += 1
		return entry

	func report_pack_progress(pack_id: String, done_bytes: int) -> void:
		per_pack_bytes[pack_id] = done_bytes
		if not on_progress.is_valid():
			return
		var sum_bytes: int = 0
		for v: Variant in per_pack_bytes.values():
			sum_bytes += int(v)
		on_progress.call(sum_bytes, total_bytes, pack_id)

	func record_success(pack_id: String) -> void:
		downloaded_ids.append(pack_id)

	func record_error(err: Result) -> void:
		if first_error == null:
			first_error = err

	func finish_worker() -> void:
		active_workers -= 1
		worker_finished.emit()
#endregion


#region Private State & Lifecycle
var _owner: Node = null                 ## 协程定时器与帧调度宿主节点
var _net_client: BaseNetworkClient = null ## 底层通用网络门面，承载 Range 206 流式续传
var _store: PatchStore = null           ## 沙盒暂存路径提供器


## 构造分包下载调度器并显式注入宿主节点、网络门面与存储管理器。
func _init(owner: Node = null, net_client: BaseNetworkClient = null, store: PatchStore = null) -> void:
	_owner = owner
	_net_client = net_client
	_store = store
#endregion


#region Public Batch & Single Pack APIs
## 按配置并发上限批量下载分包并聚合总进度，任一分包彻底失败即中止剩余队列；成功返回已下载分包 ID 数组。
func download_batch_async(
	packs: Array[PatchPackEntry],
	mirrors: PackedStringArray,
	config: PatchConfig,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	if packs.is_empty():
		return Result.ok(PackedStringArray())
	if _net_client == null or _store == null:
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchResumableDownloader dependencies are not configured.")
	if mirrors.is_empty():
		return Result.err_code(PatchState.ERR_DOWNLOAD_FAILED, "No CDN mirrors available for batch download.")

	var ctx: _BatchContext = _BatchContext.new()
	ctx.packs = packs
	ctx.mirrors = mirrors
	ctx.config = config
	ctx.on_progress = on_progress
	ctx.token = token
	for entry: PatchPackEntry in packs:
		ctx.total_bytes += entry.size

	var worker_count: int = mini(maxi(1, config.max_concurrency), packs.size())
	ctx.active_workers = worker_count
	for _w: int in range(worker_count):
		_run_worker_async(ctx)

	while ctx.active_workers > 0:
		await ctx.worker_finished

	if ctx.first_error != null:
		return ctx.first_error
	return Result.ok(ctx.downloaded_ids)


## 按镜像顺序下载单个分包至暂存 .part 文件并完成哈希与包头验签，不可重试或损坏错误立即切流下一镜像。
func download_pack_async(
	entry: PatchPackEntry,
	mirrors: PackedStringArray,
	config: PatchConfig,
	on_progress: Callable = Callable(),
	token: CancellationToken = null
) -> Result:
	if _net_client == null or _store == null:
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchResumableDownloader dependencies are not configured.")
	if mirrors.is_empty():
		return Result.err_code(PatchState.ERR_DOWNLOAD_FAILED, "No CDN mirrors available for pack: %s" % entry.id)

	var part_path: String = _store.get_staging_part_path(entry.file)
	var last_err: Result = Result.err_code(PatchState.ERR_DOWNLOAD_FAILED, "Download failed for pack: %s" % entry.id)
	for mirror_base: String in mirrors:
		var full_url: String = join_url(mirror_base, entry.file)
		var mirror_res: Result = await _download_from_mirror_async(entry, full_url, part_path, config, on_progress, token)
		if mirror_res.is_ok():
			return mirror_res
		if mirror_res.error_code() == PatchState.ERR_CANCELLED:
			return mirror_res
		last_err = mirror_res
	return last_err
#endregion


#region Worker & Mirror Failover Strategy
func _run_worker_async(ctx: _BatchContext) -> void:
	while true:
		var entry: PatchPackEntry = ctx.take_next()
		if entry == null:
			break
		var pack_progress: Callable = func(done_bytes: int, _pack_total: int) -> void:
			ctx.report_pack_progress(entry.id, done_bytes)
		var res: Result = await download_pack_async(entry, ctx.mirrors, ctx.config, pack_progress, ctx.token)
		if res.is_err():
			ctx.record_error(res)
			break
		ctx.record_success(entry.id)
	ctx.finish_worker()


## 对单个镜像执行指数退避重试；哈希失配、验签失败或不可重试 4xx 错误立即跳出当前镜像切流。
func _download_from_mirror_async(
	entry: PatchPackEntry,
	full_url: String,
	part_path: String,
	config: PatchConfig,
	on_progress: Callable,
	token: CancellationToken
) -> Result:
	var last_err: Result = Result.err_code(PatchState.ERR_DOWNLOAD_FAILED, "Mirror failed: %s" % full_url)
	for attempt: int in range(config.max_retries_per_mirror):
		if _is_cancelled(token):
			return Result.err_code(PatchState.ERR_CANCELLED, "Download cancelled.")
		var dl_task: NetworkDownload = NetworkDownload.resumable_to_part(full_url, part_path, entry.size) \
			.with_sha256(entry.sha256) \
			.with_stall_timeout(config.stall_timeout_msec) \
			.with_progress(on_progress) \
			.with_cancel(token)
		var dl_res: Result = await _net_client.download_async(dl_task)
		if dl_res.is_ok():
			var verify_res: Result = _verify_pack_envelope(part_path, entry, config)
			if verify_res.is_ok():
				return Result.ok(part_path)
			FileIO.remove_file(part_path)
			return verify_res

		var err_code: String = dl_res.error_code()
		if err_code == NetworkError.CANCELLED:
			return Result.err_code(PatchState.ERR_CANCELLED, dl_res.error_message())
		if err_code == NetworkError.HASH_MISMATCH:
			# 镜像产物完整性损坏，立即清除残片交由外层切换备用镜像
			FileIO.remove_file(part_path)
			return Result.err_code(PatchState.ERR_HASH_MISMATCH, dl_res.error_message())

		last_err = Result.err_code(PatchState.ERR_DOWNLOAD_FAILED, dl_res.error_message())
		# 404 等非可重试客户端错误立即快速切流，避免在失效镜像上空耗退避时间
		if not dl_res.is_retryable():
			break
		if attempt + 1 < config.max_retries_per_mirror:
			var delay_sec: float = config.retry_base_delay_sec * float(1 << attempt)
			await _wait_delay_async(delay_sec, token)
	return last_err


## 复核分包预期字节长度与外部注入的包头签名校验回调。
func _verify_pack_envelope(part_path: String, entry: PatchPackEntry, config: PatchConfig) -> Result:
	if entry.size > 0 and FileIO.get_file_size(part_path) != entry.size:
		return Result.err_code(PatchState.ERR_HASH_MISMATCH, "Size mismatch for pack: %s" % entry.id)
	if config.pack_verifier_cb.is_valid() and not bool(config.pack_verifier_cb.call(part_path, entry)):
		return Result.err_code(PatchState.ERR_PACK_SIGNATURE, "Pack signature invalid: %s" % entry.id)
	return Result.ok()


func _wait_delay_async(delay_sec: float, token: CancellationToken) -> void:
	if delay_sec <= 0.0:
		return
	var end_ms: int = Time.get_ticks_msec() + int(delay_sec * 1000.0)
	while Time.get_ticks_msec() < end_ms:
		if _is_cancelled(token):
			return
		if _owner != null and is_instance_valid(_owner) and _owner.is_inside_tree():
			await _owner.get_tree().process_frame
		else:
			OS.delay_msec(1)
#endregion


#region Static Utilities
## 安全拼接镜像基础地址与分包文件名，消除多余或缺失的斜杠。
static func join_url(base_url: String, file_name: String) -> String:
	var clean_base: String = base_url.strip_edges()
	var clean_file: String = file_name.strip_edges().trim_prefix("/")
	if clean_base.ends_with("/"):
		return "%s%s" % [clean_base, clean_file]
	return "%s/%s" % [clean_base, clean_file]


static func _is_cancelled(token: CancellationToken) -> bool:
	return token != null and token.is_cancelled()
#endregion
