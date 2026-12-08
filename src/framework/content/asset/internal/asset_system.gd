class_name AssetSystem
extends BaseAssetSystem

## 资源异步并发加载与内存预算缓存服务。
##
## 定位：归属 framework/content/asset，提供 res:// 资源的同步快取、并发合并加载、批量预热与水位淘汰。
## 核心流程：get_cached 直通 BudgetCache 或引擎底层缓存 -> load 并发挂接单飞票据 -> ResourceLoaderAdapter 帧轮询回填。
## 依赖边界：仅依赖 BaseAssetSystem、ResourceLoaderAdapter、BudgetCache、MemoryMeter 与 Result。

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"asset"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Constants
## 默认资源缓存字节预算上限，32 MB。
const DEFAULT_MAX_BYTES: int = 32 * 1024 * 1024
## 默认未命中缓存存活时长，2 分钟。
const DEFAULT_TTL_MSEC: int = 2 * 60 * 1000
## 触发 LRU 淘汰的水位比例。
const WATERMARK: float = 0.8
## 无法精确测算体积的资源默认占位字节数，256 KB。
const UNKNOWN_RESOURCE_BYTES: int = 256 * 1024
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
## 底层字节水位与 TTL 淘汰缓存实例。
var _cache: BudgetCache
## 引擎多线程资源加载状态机适配器。
var _loader: ResourceLoaderAdapter
## 正在并发加载中的路径单飞票据字典。
var _inflight: Dictionary = {}
## 服务是否已销毁。
var _disposed: bool = false
#endregion

#region Lifecycle
func _init(max_bytes: int = DEFAULT_MAX_BYTES, ttl_msec: int = DEFAULT_TTL_MSEC) -> void:
	_cache = BudgetCache.new(max_bytes, ttl_msec, WATERMARK)
	_loader = ResourceLoaderAdapter.new()


## 初始化资源服务。
func initialize() -> Result:
	return Result.ok()


## 销毁服务并清空全部缓存与在途写回标记。
func dispose() -> void:
	_disposed = true
	_cache.clear()
	for path: String in _inflight:
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true
#endregion

#region Public API
## 同步获取已缓存在内存中的资源实例，未命中返回 null。
func get_cached(path: String) -> Resource:
	if _disposed or path.is_empty():
		return null
	var cached := _cache.read(StringName(path)) as Resource
	if cached != null:
		return cached
	var engine_res := _loader.get_engine_cached(path)
	if engine_res != null:
		_store_cached(path, engine_res)
		return engine_res
	return null


## 异步加载指定路径资源，成功时 Result.value 为 Resource。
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
		_store_cached(path, fetched.value as Resource)
	ticket.resolve(fetched)
	if on_progress.is_valid() and fetched.is_ok():
		on_progress.call(1.0)
	return fetched


## 双阶段真并发批量预加载资源集合并实时回调综合进度。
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


## 查询指定路径的资源当前是否已在内存缓存池中命中。
func has_cached(path: String) -> bool:
	if path.is_empty() or _disposed:
		return false
	return _cache.has(StringName(path))


## 钉住指定路径的缓存资源，防止被 TTL 或水位淘汰。
func pin(path: String) -> void:
	if not path.is_empty() and not _disposed:
		_cache.pin(StringName(path))


## 解除指定路径缓存资源的钉住状态。
func unpin(path: String) -> void:
	if not path.is_empty() and not _disposed:
		_cache.unpin(StringName(path))


## 查询指定路径当前是否处于被钉住状态。
func is_pinned(path: String) -> bool:
	if path.is_empty() or _disposed:
		return false
	return _cache.is_pinned(StringName(path))


## 按 TTL 与内存水位线增量修剪未钉住冷资源。
func trim() -> void:
	if not _disposed:
		_cache.flush(0)


## 清退全部未处于钉住状态的缓存资源。
func purge_unpinned() -> void:
	if _disposed:
		return
	_cache.purge_unpinned()
	for path: String in _inflight:
		if not _cache.is_pinned(StringName(path)):
			var ticket: _InflightTicket = _inflight[path]
			if ticket != null:
				ticket.released_before_done = true


## 释放指定路径占用的缓存槽位并阻断在途写回。
func release(path: String) -> void:
	if path.is_empty():
		return
	_cache.drop(StringName(path))
	if _inflight.has(path):
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true


## 清空全部缓存与钉住标记，并阻断所有在途加载写回。
func clear() -> void:
	_cache.clear()
	for path: String in _inflight:
		var ticket: _InflightTicket = _inflight[path]
		if ticket != null:
			ticket.released_before_done = true
#endregion

#region Internal Helpers
func _store_cached(path: String, resource: Resource) -> bool:
	if _disposed or path.is_empty() or resource == null:
		return false
	var bytes := MemoryMeter.estimate_resource_bytes(resource, UNKNOWN_RESOURCE_BYTES)
	return _cache.put(StringName(path), resource, bytes, 0)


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
