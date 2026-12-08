class_name StorageSystem
extends BaseStorageSystem

## 本地原子加密存储与显式云盘同步服务。
##
## 定位：归属 framework/platform/storage/internal，直接编排 BudgetCache 内存快取、DiskStorageDriver 原子落盘与 CloudStorageBackend 云端同步。
## 核心流程：read_async 先查 L1 深拷贝缓存再读 L2 磁盘并执行版本迁移 -> write_async 同键串行加锁原子写盘并按需触发后台云推送。
## 依赖边界：仅依赖 BaseStorageSystem、StorageItem、DiskStorageDriver、CloudStorageBackend、StorageMigrator、BudgetCache、MemoryMeter、CryptoDigest 与 Result。

signal _write_lock_changed

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"storage"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"logger", &"net"]
#endregion

#region Constants
## L1 内存缓存默认最大字节预算，32 MB。
const DEFAULT_CACHE_MAX_BYTES: int = 32 * 1024 * 1024
## L1 内存缓存默认 TTL 毫秒数，2 分钟。
const DEFAULT_CACHE_TTL_MSEC: int = 2 * 60 * 1000
## L1 内存缓存淘汰水位线。
const CACHE_WATERMARK: float = 0.8
#endregion

#region Dependencies & State
var _log_service: BaseFrameworkLogger = null
var _network_service: BaseNetworkClient = null

var _cache: BudgetCache
var _disk: DiskStorageDriver
var _cloud: CloudStorageBackend
var _migrator: StorageMigrator

var _items: Dictionary = {}
var _inflight_writes: int = 0
var _active_write_keys: Dictionary = {}
var _write_wait_queues: Dictionary = {}
var _next_write_ticket: int = 0
var _disposed: bool = false

var _save_master_passphrase: String = ""
var _save_bind_device: bool = true
var _save_auto_compress: bool = true
var _save_allow_plaintext_fallback: bool = false
var _derived_save_keys: Dictionary = {}
#endregion


#region Lifecycle
func _init(log_service: BaseFrameworkLogger = null, network_service: BaseNetworkClient = null) -> void:
	_log_service = log_service
	_network_service = network_service
	_cache = BudgetCache.new(DEFAULT_CACHE_MAX_BYTES, DEFAULT_CACHE_TTL_MSEC, CACHE_WATERMARK)
	_disk = DiskStorageDriver.new(_log_service)
	_cloud = CloudStorageBackend.new(_network_service)
	_migrator = StorageMigrator.new()


## 初始化存储服务。
func initialize() -> Result:
	_disposed = false
	return Result.ok()


## 等待所有进行中写任务落盘后清空状态。
func shutdown_async() -> Result:
	var flush_res := await flush_async(3.0)
	clear()
	return flush_res


## 销毁存储服务并唤醒悬挂锁队列。
func dispose() -> void:
	_disposed = true
	_active_write_keys.clear()
	_write_wait_queues.clear()
	clear_save_encryption()
	_write_lock_changed.emit()
	clear()


## 注入日志服务依赖。
func set_log_service(log_service: BaseFrameworkLogger) -> void:
	_log_service = log_service
	if _disk != null:
		_disk.set_log_service(log_service)


## 注入网络客户端服务依赖。
func set_network_service(network_service: BaseNetworkClient) -> void:
	_network_service = network_service
	if _cloud != null:
		_cloud.set_network_service(network_service)
#endregion


#region Configuration & Cache Management
func bind(item: StorageItem) -> void:
	if item == null or item.key_id.is_empty():
		_log_error("Cannot bind invalid or empty key_id StorageItem.")
		return
	_items[StringName(item.key_id)] = item


func is_bound(key_id: StringName) -> bool:
	return not key_id.is_empty() and _items.has(key_id)


func get_bound_item(key_id: StringName) -> StorageItem:
	return _items.get(key_id, null) if not key_id.is_empty() else null


func release(key_id: String) -> void:
	var clean := key_id.strip_edges()
	if not clean.is_empty() and _cache != null:
		_cache.drop(StringName(clean))


func clear() -> void:
	if _cache != null:
		_cache.clear()
	if _migrator != null:
		_migrator.clear()
	_derived_save_keys.clear()
	_items.clear()


func register_migration(
	key_id: StringName,
	from_version: int,
	to_version: int,
	migrate_fn: Callable
) -> Result:
	return _migrator.register_migration(key_id, from_version, to_version, migrate_fn)


func set_save_encryption(
	passphrase: String,
	bind_device: bool = true,
	auto_compress: bool = true,
	allow_plaintext_fallback: bool = false
) -> void:
	var clean_pass := passphrase.strip_edges()
	if clean_pass.is_empty():
		clear_save_encryption()
		return
	_save_master_passphrase = clean_pass
	_save_bind_device = bind_device
	_save_auto_compress = auto_compress
	_save_allow_plaintext_fallback = allow_plaintext_fallback
	_derived_save_keys.clear()


func clear_save_encryption() -> void:
	_save_master_passphrase = ""
	_save_bind_device = true
	_save_auto_compress = true
	_save_allow_plaintext_fallback = false
	_derived_save_keys.clear()


func is_save_encryption_enabled() -> bool:
	return not _save_master_passphrase.is_empty()


func flush_async(timeout_seconds: float = 3.0) -> Result:
	if _inflight_writes <= 0:
		return Result.ok()
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return Result.ok()
	var start_msec := Time.get_ticks_msec()
	while _inflight_writes > 0:
		if timeout_seconds > 0.0 and float(Time.get_ticks_msec() - start_msec) / 1000.0 >= timeout_seconds:
			return Result.err_ex(
				ERR_FLUSH_TIMEOUT,
				"Timed out waiting for %d in-flight storage writes." % _inflight_writes,
				{"inflight_writes": _inflight_writes, "timeout_seconds": timeout_seconds},
				true, null, FrameworkError.CATEGORY_TIMEOUT
			)
		await tree.process_frame
	return Result.ok()


func get_diagnostics() -> Dictionary:
	return {
		"bound_items_count": _items.size(),
		"inflight_writes": _inflight_writes,
		"active_write_locks": _active_write_keys.size(),
		"save_encryption_enabled": is_save_encryption_enabled(),
		"save_bind_device": _save_bind_device if is_save_encryption_enabled() else false,
		"save_auto_compress": _save_auto_compress if is_save_encryption_enabled() else false,
	}
#endregion


#region Local Persistence & Cloud Sync
func read_async(target: Variant) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)

	if not item.key_id.is_empty():
		var cached: Variant = _cache.read(item.key_id)
		if cached != null:
			return Result.ok(_clone_payload(cached))

	if item.disk_path.is_empty():
		return Result.err_ex(ERR_NOT_FOUND, "No local data found for '%s'." % String(item.key_id), {"key_id": String(item.key_id)}, false, ERR_DOES_NOT_EXIST, FrameworkError.CATEGORY_NOT_FOUND)

	var disk_res := _read_disk_item(item)
	if disk_res.is_err():
		return disk_res
	return _apply_migration_and_cache(item, disk_res.value, true)


func write_async(target: Variant, data: Variant) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)
	if data == null:
		return Result.err_ex(ERR_INVALID_PARAM, "Storage write failed: data cannot be null for '%s'." % String(item.key_id), {"key_id": String(item.key_id)}, false, null, FrameworkError.CATEGORY_PARAM)

	var lock_key := _get_lock_key(item)
	_inflight_writes += 1
	await _acquire_write_lock(lock_key)

	var stamped: Variant = _migrator.stamp_version(item, _clone_payload(data))
	var mem_res := _put_cache(item, stamped)
	if mem_res.is_err():
		_release_write_lock(lock_key)
		_inflight_writes = maxi(0, _inflight_writes - 1)
		return mem_res

	if not item.disk_path.is_empty():
		var disk_res := _write_disk_item(item, stamped)
		if disk_res.is_err():
			_release_write_lock(lock_key)
			_inflight_writes = maxi(0, _inflight_writes - 1)
			return disk_res

	if _has_cloud_target(item):
		_spawn_background_cloud_push(item, stamped)

	_release_write_lock(lock_key)
	_inflight_writes = maxi(0, _inflight_writes - 1)
	return Result.ok()


func pull_cloud_async(target: Variant) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)
	var cloud_res := await _cloud.pull_async(item)
	if cloud_res.is_err():
		return cloud_res
	return _apply_migration_and_cache(item, cloud_res.value, false)


func push_cloud_async(target: Variant, data: Variant = null) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)
	var payload: Variant = data
	if payload == null:
		var local_res := await read_async(item)
		if local_res.is_err():
			return local_res
		payload = local_res.value
	var stamped: Variant = _migrator.stamp_version(item, _clone_payload(payload))
	return await _cloud.push_async(item, stamped)


func delete_async(target: Variant) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)
	if not item.key_id.is_empty():
		_cache.drop(item.key_id)
	if not item.disk_path.is_empty():
		var disk_res := _disk.delete_item(item.disk_path)
		if disk_res.is_err() and disk_res.error_code() != ERR_NOT_FOUND:
			return disk_res
	return Result.ok()


func has(target: Variant) -> Result:
	var item := _resolve_item(target)
	if item == null:
		return _err_unbound(target)
	if not item.key_id.is_empty() and _cache.has(item.key_id):
		return Result.ok(true)
	if not item.disk_path.is_empty():
		return _disk.has_item(item.disk_path)
	return Result.ok(false)
#endregion


#region Internal Helpers
func _resolve_item(target: Variant) -> StorageItem:
	if target is StorageItem:
		var item := target as StorageItem
		if item.key_id.is_empty() and item.disk_path.is_empty() and item.remote_url.is_empty():
			return null
		return item
	if target is String or target is StringName:
		var raw := String(target).strip_edges()
		return _items.get(StringName(raw), null) if not raw.is_empty() else null
	return null


func _apply_migration_and_cache(item: StorageItem, raw_data: Variant, from_disk: bool) -> Result:
	var mig_res := _migrator.migrate_if_needed(item, raw_data)
	if mig_res.is_err():
		return mig_res
	var mig_info: Dictionary = mig_res.value
	var final_data: Variant = mig_info["data"]
	_put_cache(item, final_data)
	if not item.disk_path.is_empty() and (bool(mig_info["migrated"]) or not from_disk):
		_write_disk_item(item, final_data)
	return Result.ok(_clone_payload(final_data))


func _put_cache(item: StorageItem, data: Variant) -> Result:
	if item.key_id.is_empty():
		return Result.ok()
	var copy: Variant = _clone_payload(data)
	var bytes := MemoryMeter.estimate_bytes(copy)
	var ttl_msec: int = -1
	if item.memory_ttl > 0.0:
		ttl_msec = int(item.memory_ttl * 1000.0)
	elif item.memory_ttl == 0.0:
		ttl_msec = 0
	if _cache.put(item.key_id, copy, bytes, ttl_msec):
		return Result.ok()
	return Result.err_ex(ERR_MEMORY_LIMIT_EXCEEDED, "Memory limit exceeded for '%s'." % String(item.key_id), {"key": String(item.key_id)}, false, ERR_OUT_OF_MEMORY, FrameworkError.CATEGORY_GENERAL)


func _read_disk_item(item: StorageItem) -> Result:
	var enc_key := _resolve_encryption_key(item)
	var using_global := item.encryption_key.is_empty() and item.use_global_encryption and not enc_key.is_empty()
	var compressed := item.compressed or (using_global and _save_auto_compress)
	var allow_plain := using_global and _save_allow_plaintext_fallback
	return _disk.read_item(item.disk_path, item.payload_type, item.use_backup, compressed, enc_key, allow_plain, item.expected_md5)


func _write_disk_item(item: StorageItem, data: Variant) -> Result:
	var enc_key := _resolve_encryption_key(item)
	var using_global := item.encryption_key.is_empty() and item.use_global_encryption and not enc_key.is_empty()
	var compressed := item.compressed or (using_global and _save_auto_compress)
	return _disk.write_item(item.disk_path, data, item.payload_type, item.use_backup, compressed, enc_key)


func _resolve_encryption_key(item: StorageItem) -> String:
	if not item.encryption_key.is_empty():
		return item.encryption_key
	if not item.use_global_encryption or _save_master_passphrase.is_empty():
		return ""
	var salt_id: StringName = item.key_id if not item.key_id.is_empty() else StringName(item.disk_path)
	if _derived_save_keys.has(salt_id):
		return str(_derived_save_keys[salt_id])
	var derived := CryptoDigest.derive_passphrase(_save_master_passphrase, String(salt_id), _save_bind_device)
	if not derived.is_empty():
		_derived_save_keys[salt_id] = derived
	return derived


func _has_cloud_target(item: StorageItem) -> bool:
	if item.remote_url.is_empty() and item.steam_cloud_file.is_empty():
		return false
	if item.remote_url.begins_with(CloudStorageBackend.STEAM_SCHEME_PREFIX) and not _cloud.is_steam_cloud_available():
		return false
	return true


func _spawn_background_cloud_push(item: StorageItem, data: Variant) -> void:
	_inflight_writes += 1
	(func() -> void:
		var res := await _cloud.push_async(item, data)
		if res.is_err():
			_log_warn("Background cloud push failed for '%s': %s" % [String(item.key_id), res.error_message()])
		_inflight_writes = maxi(0, _inflight_writes - 1)
	).call()


static func _clone_payload(value: Variant) -> Variant:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	if value is Array:
		return (value as Array).duplicate(true)
	if value is PackedByteArray:
		return (value as PackedByteArray).duplicate()
	return value


static func _err_unbound(target: Variant) -> Result:
	return Result.err_ex(ERR_UNBOUND_ITEM, "StorageItem not bound: '%s'." % str(target), {"target": str(target)}, false, null, FrameworkError.CATEGORY_PARAM)


static func _get_lock_key(item: StorageItem) -> StringName:
	if not item.key_id.is_empty():
		return item.key_id
	if not item.disk_path.is_empty():
		return StringName(item.disk_path)
	return StringName(item.remote_url)


func _acquire_write_lock(lock_key: StringName) -> void:
	if lock_key.is_empty() or _disposed:
		return
	var queue: Array = _write_wait_queues.get(lock_key, [])
	if not _active_write_keys.has(lock_key) and queue.is_empty():
		_active_write_keys[lock_key] = true
		return

	_next_write_ticket += 1
	var ticket := _next_write_ticket
	queue.append(ticket)
	_write_wait_queues[lock_key] = queue

	while not _disposed:
		var cur_queue: Array = _write_wait_queues.get(lock_key, [])
		if not _active_write_keys.has(lock_key) and not cur_queue.is_empty() and int(cur_queue[0]) == ticket:
			cur_queue.pop_front()
			if cur_queue.is_empty():
				_write_wait_queues.erase(lock_key)
			_active_write_keys[lock_key] = true
			return
		await _write_lock_changed


func _release_write_lock(lock_key: StringName) -> void:
	if not lock_key.is_empty():
		_active_write_keys.erase(lock_key)
		_write_lock_changed.emit()


func _log_warn(message: String) -> void:
	if _log_service != null:
		_log_service.warn("StorageSystem", message)
	else:
		push_warning("StorageSystem: %s" % message)


func _log_error(message: String) -> void:
	if _log_service != null:
		_log_service.error("StorageSystem", message)
	else:
		push_error("StorageSystem: %s" % message)
#endregion
