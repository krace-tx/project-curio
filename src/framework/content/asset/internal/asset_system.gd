class_name AssetSystem
extends BaseAssetSystem

## 按 [code]res://[/code] 路径加载与管理资源。纯 RefCounted 实现，轻量、零 SceneTree 定时器耦合。[br]
##
## [b]核心设计机制：[/b][br]
## 1. [b]同步缓存直通（[method get_cached]）[/b]：高频路径（如 SFX 播放）同步读取已缓存资源，零协程状态机分配、零帧延迟；[br]
## 2. [b]信号驱动请求合并（Signal-Driven Inflight Ticket）[/b]：同一路径的并发 [method load] 挂接在同一票据信号上，
##    共享底层线程进度并在完成当帧立即广播唤醒所有等待协程；[br]
## 3. [b]双阶段真并发预加载（[method preload_batch]）[/b]：先批量向引擎多线程队列点火全部未缓存路径，再统一收割并合成平滑进度；[br]
## 4. [b]分级修剪与释放屏障（Trim / Purge / Release Barrier）[/b]：支持 [method trim] 水位修剪与 [method purge_unpinned] 保护钉住清仓；
##    加载中途被释放的路径自动标记 [code]released_before_done[/code]，杜绝脏写回。

#region Module Dependency Manifest
const MODULE_ID: StringName = &"asset"
const REQUIRED_MODULES: Array[StringName] = []
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Inner Types
class _InflightTicket extends RefCounted:
	signal progressed(ratio: float)
	signal completed(result: Result)
	var released_before_done: bool = false
	var resolved: bool = false
	var last_progress: float = 0.0
	var result: Result = null

	func report(p_ratio: float) -> void:
		if resolved:
			return
		var clamped := clampf(p_ratio, 0.0, 1.0)
		if clamped > last_progress:
			last_progress = clamped
			progressed.emit(clamped)

	func resolve(p_result: Result) -> void:
		if resolved:
			return
		resolved = true
		result = p_result
		if p_result != null and p_result.is_ok():
			last_progress = 1.0
			progressed.emit(1.0)
		completed.emit(p_result)
#endregion

#region State
var _cache: AssetCache
var _loader: ResourceLoaderAdapter
var _inflight: Dictionary = {}
var _disposed: bool = false
#endregion

#region Lifecycle
func _init(max_bytes: int = AssetCache.DEFAULT_MAX_BYTES, ttl_msec: int = AssetCache.DEFAULT_TTL_MSEC) -> void:
	_cache = AssetCache.new(max_bytes, ttl_msec)
	_loader = ResourceLoaderAdapter.new()


func initialize() -> Result:
	return Result.ok()


func dispose() -> void:
	_disposed = true
	_cache.dispose()
	for path: String in _inflight:
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true
#endregion

#region Public API
## 同步获取已缓存在内存中的资源实例（零协程分配、零磁盘 I/O）。未命中返回 null。
func get_cached(path: String) -> Resource:
	if _disposed or path.is_empty():
		return null
	var cached := _cache.read(path) as Resource
	if cached != null:
		return cached
	var engine_res := _loader.get_engine_cached(path)
	if engine_res != null:
		_cache.store(path, engine_res)
		return engine_res
	return null


## 异步加载 [param path]。必须 [code]await[/code] 才能拿到 [Result]；成功时 [member Result.value] 为 [Resource]。
func load(path: String, on_progress: Callable = Callable()) -> Result:
	if _disposed:
		return Result.err_code("Asset.Disposed", "AssetSystem has been disposed.")
	if path.is_empty():
		return Result.err_code("Asset.EmptyPath", "Load failed: path is empty.")

	var cached := get_cached(path)
	if cached != null:
		if on_progress.is_valid():
			on_progress.call(1.0)
		return Result.ok(cached)

	if _inflight.has(path):
		return await _await_existing_ticket(_inflight[path] as _InflightTicket, on_progress)

	if not _loader.exists(path):
		return Result.err_code("Asset.NotFound", "Asset not found: '%s'." % path)

	var ticket := _InflightTicket.new()
	_inflight[path] = ticket
	var relay := func(r: float) -> void:
		ticket.report(r)
		if on_progress.is_valid():
			on_progress.call(ticket.last_progress)

	var fetched: Result = await _loader.load_threaded(path, relay)
	_inflight.erase(path)
	if not _disposed and not ticket.released_before_done and fetched.is_ok():
		_cache.store(path, fetched.value as Resource)
	ticket.resolve(fetched)
	if on_progress.is_valid() and fetched.is_ok():
		on_progress.call(1.0)
	return fetched


## 双阶段真并发批量预加载一组资源路径至内存缓存中，并按已完成权重实时回调平滑进度。
func preload_batch(paths: Array[String], on_progress: Callable = Callable()) -> Result:
	if _disposed:
		return Result.err_code("Asset.Disposed", "AssetSystem has been disposed.")
	if paths.is_empty():
		if on_progress.is_valid():
			on_progress.call(1.0)
		return Result.ok({})

	var loaded_map: Dictionary = {}
	var pending_paths: Array[String] = []
	var progress_map: Dictionary = {}

	for path: String in paths:
		if path.is_empty() or progress_map.has(path):
			continue
		var cached := get_cached(path)
		if cached != null:
			loaded_map[path] = cached
			progress_map[path] = 1.0
			continue
		if not _loader.exists(path):
			return Result.err_code("Asset.NotFound", "Asset not found in batch preload: '%s'." % path)
		_loader.request_threaded(path)
		progress_map[path] = 0.0
		pending_paths.append(path)

	var total_count: int = progress_map.size()
	if total_count == 0:
		if on_progress.is_valid():
			on_progress.call(1.0)
		return Result.ok(loaded_map)

	_emit_batch_progress(progress_map, total_count, on_progress)
	for path: String in pending_paths:
		var item_path: String = path
		var sub_cb := func(r: float) -> void:
			progress_map[item_path] = maxf(float(progress_map.get(item_path, 0.0)), clampf(r, 0.0, 1.0))
			_emit_batch_progress(progress_map, total_count, on_progress)
		var res: Result = await self.load(item_path, sub_cb)
		if res.is_err():
			return res
		loaded_map[item_path] = res.value
		progress_map[item_path] = 1.0
		_emit_batch_progress(progress_map, total_count, on_progress)

	return Result.ok(loaded_map)


## 查询指定路径的资源当前是否已在内存缓存池中命中（未过期）。
func has_cached(path: String) -> bool:
	if path.is_empty() or _disposed:
		return false
	return _cache.has(path)


## 钉住指定路径的缓存资源，期间不会被 TTL、LRU 水位或 [method purge_unpinned] 淘汰。
func pin(path: String) -> void:
	if not path.is_empty() and not _disposed:
		_cache.pin(path)


## 解除指定路径缓存资源的钉住状态。
func unpin(path: String) -> void:
	if not path.is_empty() and not _disposed:
		_cache.unpin(path)


## 查询指定路径当前是否处于被钉住状态。
func is_pinned(path: String) -> bool:
	if path.is_empty() or _disposed:
		return false
	return _cache.is_pinned(path)


## 按 TTL 与内存水位线增量修剪未钉住冷资源。
func trim() -> void:
	if not _disposed:
		_cache.trim()


## 清退全部未处于钉住状态的缓存资源（严格保留已钉住资源）。
func purge_unpinned() -> void:
	if _disposed:
		return
	_cache.purge_unpinned()
	for path: String in _inflight:
		if not _cache.is_pinned(path):
			var ticket: _InflightTicket = _inflight[path]
			if ticket != null:
				ticket.released_before_done = true


## 释放 [param path] 占用的缓存槽。若该路径正在加载中，标记完成后不再写回缓存。
func release(path: String) -> void:
	if path.is_empty():
		return
	_cache.drop(path)
	if _inflight.has(path):
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true


## 丢掉全部缓存（含钉住标记）。正在 [method load] 的完成后也不再写回。
func clear() -> void:
	_cache.clear()
	for path: String in _inflight:
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true
#endregion

#region Internal Helpers
func _await_existing_ticket(ticket: _InflightTicket, on_progress: Callable) -> Result:
	if ticket.resolved:
		if on_progress.is_valid() and ticket.result != null and ticket.result.is_ok():
			on_progress.call(1.0)
		return ticket.result
	var forwarder := func(r: float) -> void:
		if on_progress.is_valid():
			on_progress.call(r)
	if on_progress.is_valid():
		if ticket.last_progress > 0.0:
			on_progress.call(ticket.last_progress)
		ticket.progressed.connect(forwarder)
	var out: Result = await ticket.completed
	if on_progress.is_valid() and ticket.progressed.is_connected(forwarder):
		ticket.progressed.disconnect(forwarder)
	return out


static func _emit_batch_progress(progress_map: Dictionary, total_count: int, on_progress: Callable) -> void:
	if not on_progress.is_valid() or total_count <= 0:
		return
	var acc: float = 0.0
	for k: String in progress_map:
		acc += float(progress_map[k])
	on_progress.call(clampf(acc / float(total_count), 0.0, 1.0))
#endregion
