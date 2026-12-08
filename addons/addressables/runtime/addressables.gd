@tool
class_name Addressables
extends RefCounted

## 寻址分包运行时全局门面，提供逻辑键与标签加载、三态模拟、引用计数与纯资源分包热卸载。
##
## 定位：对业务层屏蔽物理路径、分包拓扑依赖下载、加密验签挂载与底层多线程加载细节。
## 核心流程：ensure_catalog -> 按拓扑就绪分包 -> 并发加载资产并分配句柄 -> 引用归零进入宽限池与解挂回收。
## 依赖边界：归属 addons/addressables/runtime，纯独立自包含实现，通过可选回调钩子桥接宿主框架。

#region Inner Ticket
## 同一虚拟路径并发异步加载合并票据。
class _LoadTicket extends RefCounted:
	signal completed(res: Resource)
	var done: bool = false
	var asset: Resource = null

	func finish(loaded: Resource) -> void:
		if done:
			return
		done = true
		asset = loaded
		completed.emit(loaded)
#endregion


#region Static State
## 内存寻址目录实例。
static var _catalog: AddressableCatalog = AddressableCatalog.new()
## 目录是否已执行过首次自动加载。
static var _initialized: bool = false
## 当前生效的运行模式。
static var _play_mode: AddressableEnums.PlayMode = AddressableEnums.PlayMode.FAST
## VIRTUAL 模拟态按需挂载延迟毫秒数。
static var _virtual_delay_ms: int = 0
## VIRTUAL 模拟态下是否拦截未挂载按需组的同步越界路径访问。
static var _enforce_virtual_isolation: bool = true
## 已就绪挂载的分包集合，键为分组标识字符串。
static var _mounted_groups: Dictionary = {}
## 本进程曾激活过脚本的分包集合，锁定至重启前禁止热卸载。
static var _locked_code_groups: Dictionary = {}
## 各分包当前活跃句柄引用计数表。
static var _group_refs: Dictionary = {}
## 各虚拟路径当前活跃句柄引用计数表。
static var _path_refs: Dictionary = {}
## 活跃强引用资源表。
static var _active_assets: Dictionary = {}
## 引用归零后的宽限缓存池，存储资源与过期时间戳字典。
static var _grace_cache: Dictionary = {}
## 飞行中的并发加载票据表。
static var _inflight: Dictionary = {}
## 引用归零宽限保留秒数。
static var _grace_sec: float = 15.0

## 外部注入的分包下载与挂载就绪钩子。
static var _ensure_group_cb: Callable = Callable()
## 外部注入的纯资源分包运行期解挂钩子。
static var _unmount_group_cb: Callable = Callable()
## 外部注入的自定义底层资产加载钩子。
static var _asset_loader_cb: Callable = Callable()
## 外部注入的自定义底层资产缓存释放钩子。
static var _asset_releaser_cb: Callable = Callable()
#endregion


#region Configuration & Lifecycle
## 注入宿主框架的分包就绪、分包解挂、资产加载与缓存释放桥接钩子。
static func configure_hooks(
	ensure_group_cb: Callable = Callable(),
	unmount_group_cb: Callable = Callable(),
	asset_loader_cb: Callable = Callable(),
	asset_releaser_cb: Callable = Callable()
) -> void:
	_ensure_group_cb = ensure_group_cb
	_unmount_group_cb = unmount_group_cb
	_asset_loader_cb = asset_loader_cb
	_asset_releaser_cb = asset_releaser_cb


## 显式设定运行模拟模式与虚拟网络延迟毫秒数，独立导出真机态强制锁定 PACKED。
static func set_play_mode(mode: AddressableEnums.PlayMode, virtual_delay_ms: int = 0) -> void:
	if OS.has_feature("standalone"):
		_play_mode = AddressableEnums.PlayMode.PACKED
	else:
		_play_mode = mode
	_virtual_delay_ms = maxi(0, virtual_delay_ms)


## 返回当前生效的运行模拟模式。
static func get_play_mode() -> AddressableEnums.PlayMode:
	_ensure_initialized()
	return _play_mode


## 重新加载运行时寻址目录与全局模拟设置。
static func reload_catalog(catalog_path: String = AddressableEnums.RUNTIME_CATALOG_PATH) -> bool:
	var settings: AddressableSettings = AddressableSettings.load_or_default()
	_grace_sec = settings.release_grace_seconds
	_enforce_virtual_isolation = settings.enforce_virtual_isolation
	set_play_mode(settings.play_mode, settings.virtual_mount_delay_ms)
	_initialized = true
	var ok: bool = _catalog.load_from_file(catalog_path)
	_seed_builtin_groups()
	return ok


## 清空全部缓存、引用计数表与挂载状态，供测试隔离或停机回收调用。
static func clear_cache() -> void:
	_catalog.clear()
	_mounted_groups.clear()
	_locked_code_groups.clear()
	_group_refs.clear()
	_path_refs.clear()
	_active_assets.clear()
	_grace_cache.clear()
	_inflight.clear()
	_initialized = false
#endregion


#region Public Query & Load API
## 获取底层寻址目录只读引用。
static func get_catalog() -> AddressableCatalog:
	_ensure_initialized()
	return _catalog


## 将逻辑寻址键或 UID 解析为物理虚拟路径，虚拟隔离开启时拦截未挂载按需组同步访问。
static func resolve_path(key_or_uid: StringName) -> String:
	_ensure_initialized()
	var vpath: String = _catalog.resolve_virtual_path(String(key_or_uid))
	if not vpath.is_empty() and not check_virtual_access(vpath):
		return ""
	return vpath


## 校验虚拟模拟态下指定路径所属分包是否已就绪，开启严格隔离且未挂载时发出告警并返回 false。
static func check_virtual_access(vpath: String) -> bool:
	_ensure_initialized()
	if _play_mode != AddressableEnums.PlayMode.VIRTUAL or not _enforce_virtual_isolation:
		return true
	var gid: String = _catalog.resolve_owning_group(vpath)
	if gid == "base" or _mounted_groups.has(gid):
		return true
	push_warning("[Addressables] Virtual isolation blocked unmounted group '%s' access: %s" % [gid, vpath])
	return false


## 查询指定逻辑寻址键或路径所属的分包组标识。
static func resolve_group(key_or_path: StringName) -> StringName:
	_ensure_initialized()
	return StringName(_catalog.resolve_owning_group(String(key_or_path)))


## 查询指定分包组当前活跃句柄引用总数。
static func get_group_ref_count(group_id: StringName) -> int:
	return int(_group_refs.get(String(group_id), 0))


## 判断指定分包组当前是否已完成挂载就绪。
static func is_group_mounted(group_id: StringName) -> bool:
	_ensure_initialized()
	var gid: String = String(group_id)
	return gid == "base" or _play_mode == AddressableEnums.PlayMode.FAST or _mounted_groups.has(gid)


## 按拓扑顺序确保目标分包组及其全部前置依赖分包下载并挂载就绪。
static func ensure_group_ready_async(group_id: StringName) -> bool:
	_ensure_initialized()
	var gid: String = String(group_id)
	if gid.is_empty() or gid == "base" or _play_mode == AddressableEnums.PlayMode.FAST:
		return true
	var chain: PackedStringArray = _catalog.expand_group_dependencies(gid)
	if chain.is_empty():
		chain.append(gid)
	for dep_id: String in chain:
		if not await _mount_single_group_async(dep_id):
			return false
	return true


## 按逻辑键、UID 或虚拟路径异步加载资产并返回引用计数句柄，可选绑定宿主节点自动释放。
static func load_async(key_or_uid: StringName, bind_owner: Node = null) -> AddressableHandle:
	_ensure_initialized()
	_trim_expired_grace()
	var query: String = String(key_or_uid)
	var vpath: String = _catalog.resolve_virtual_path(query)
	if vpath.is_empty():
		return AddressableHandle.create_err(key_or_uid, "Unresolved addressable key: " + query)
	var group_str: String = _catalog.resolve_owning_group(query)
	if not await ensure_group_ready_async(StringName(group_str)):
		return AddressableHandle.create_err(key_or_uid, "Group mount failed: " + group_str)

	var res: Resource = await _acquire_resource_async(vpath)
	if res == null:
		return AddressableHandle.create_err(key_or_uid, "Resource load failed: " + vpath)

	var canon: String = _catalog.resolve_canonical_key(query)
	var final_key: StringName = StringName(canon if not canon.is_empty() else query)
	_retain_ref(vpath, group_str, res)
	var handle: AddressableHandle = AddressableHandle.create_ok(
		final_key, vpath, StringName(group_str), res, _on_handle_released
	)
	return handle.bind_to(bind_owner) if bind_owner != null else handle


## 按业务标签批量并发加载全部匹配资产并返回句柄数组。
static func load_label_async(label: StringName, bind_owner: Node = null) -> Array[AddressableHandle]:
	_ensure_initialized()
	var keys: PackedStringArray = _catalog.get_keys_by_label(String(label))
	var handles: Array[AddressableHandle] = []
	for k: String in keys:
		var h: AddressableHandle = await load_async(StringName(k), bind_owner)
		if h.is_valid():
			handles.append(h)
	return handles


## 异步加载 PackedScene 寻址目标并实例化为场景节点，节点退树时自动释放关联句柄。
static func instantiate_async(key_or_uid: StringName, parent: Node = null) -> Node:
	var handle: AddressableHandle = await load_async(key_or_uid)
	if not handle.is_valid():
		return null
	var packed: PackedScene = handle.get_asset() as PackedScene
	if packed == null:
		handle.release()
		return null
	var inst: Node = packed.instantiate()
	if inst == null:
		handle.release()
		return null
	handle.bind_to(inst)
	if parent != null:
		parent.add_child(inst)
	return inst


## 显式释放单个句柄。
static func release(handle: AddressableHandle) -> void:
	if handle != null:
		handle.release()


## 扫描并解挂全部零活跃引用的纯资源按需分包，返回本次成功解挂的分包标识数组。
static func unmount_unused_groups() -> PackedStringArray:
	_ensure_initialized()
	var unmounted: PackedStringArray = PackedStringArray()
	var candidates: Array = _mounted_groups.keys()
	for raw_id: Variant in candidates:
		var gid: String = str(raw_id)
		if _can_unmount_group(gid) and _execute_group_unmount(gid):
			unmounted.append(gid)
	return unmounted
#endregion


#region Internal Lifecycle & Mounting
static func _ensure_initialized() -> void:
	if not _initialized:
		reload_catalog()


static func _seed_builtin_groups() -> void:
	_mounted_groups["base"] = true
	for gid: String in _catalog.get_all_groups():
		var meta: Dictionary = _catalog.get_group_meta(gid)
		if bool(meta.get("ship_in_base", false)):
			_mounted_groups[gid] = true
			if bool(meta.get("allow_scripts", false)):
				_locked_code_groups[gid] = true


static func _mount_single_group_async(gid: String) -> bool:
	if _mounted_groups.has(gid):
		return true
	var meta: Dictionary = _catalog.get_group_meta(gid)
	if _play_mode == AddressableEnums.PlayMode.VIRTUAL:
		if _virtual_delay_ms > 0:
			var tree: SceneTree = Engine.get_main_loop() as SceneTree
			if tree != null:
				await tree.create_timer(float(_virtual_delay_ms) / 1000.0).timeout
		_mark_group_mounted(gid, meta)
		return true

	var ok: bool = false
	if _ensure_group_cb.is_valid():
		var cb_ret: Variant = await _ensure_group_cb.call(StringName(gid))
		ok = bool(cb_ret)
	else:
		ok = _fallback_mount_local_pck(gid)
	if ok:
		_mark_group_mounted(gid, meta)
	return ok


static func _mark_group_mounted(gid: String, meta: Dictionary) -> void:
	_mounted_groups[gid] = true
	if bool(meta.get("allow_scripts", false)):
		_locked_code_groups[gid] = true


static func _fallback_mount_local_pck(gid: String) -> bool:
	for candidate: String in [
		"user://addressables/packs/%s.pck" % gid,
		"res://build/addressables/packs/%s.pck" % gid,
	]:
		if FileAccess.file_exists(candidate) and ProjectSettings.load_resource_pack(candidate, true):
			return true
	return not OS.has_feature("standalone")


static func _acquire_resource_async(vpath: String) -> Resource:
	if _active_assets.has(vpath):
		return _active_assets[vpath] as Resource
	if _grace_cache.has(vpath):
		var grace_rec: Dictionary = _grace_cache[vpath] as Dictionary
		_grace_cache.erase(vpath)
		return grace_rec.get("asset") as Resource
	if _inflight.has(vpath):
		var existing: _LoadTicket = _inflight[vpath] as _LoadTicket
		if not existing.done:
			await existing.completed
		return existing.asset

	var ticket: _LoadTicket = _LoadTicket.new()
	_inflight[vpath] = ticket
	var loaded: Resource = await _load_raw_resource_async(vpath)
	_inflight.erase(vpath)
	ticket.finish(loaded)
	return loaded


static func _load_raw_resource_async(vpath: String) -> Resource:
	if _asset_loader_cb.is_valid():
		var ret: Variant = await _asset_loader_cb.call(vpath)
		if ret is Resource:
			return ret as Resource
	if not ResourceLoader.exists(vpath):
		return null
	var err: Error = ResourceLoader.load_threaded_request(vpath)
	if err != OK:
		return ResourceLoader.load(vpath)
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	while ResourceLoader.load_threaded_get_status(vpath) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if tree == null:
			break
		await tree.process_frame
	return ResourceLoader.load_threaded_get(vpath)


static func _retain_ref(vpath: String, group_str: String, res: Resource) -> void:
	_active_assets[vpath] = res
	_path_refs[vpath] = int(_path_refs.get(vpath, 0)) + 1
	_group_refs[group_str] = int(_group_refs.get(group_str, 0)) + 1


static func _on_handle_released(vpath: String, group_id: StringName) -> void:
	var gstr: String = String(group_id)
	var next_g: int = maxi(0, int(_group_refs.get(gstr, 0)) - 1)
	if next_g == 0:
		_group_refs.erase(gstr)
	else:
		_group_refs[gstr] = next_g

	var next_p: int = maxi(0, int(_path_refs.get(vpath, 0)) - 1)
	if next_p > 0:
		_path_refs[vpath] = next_p
		return
	_path_refs.erase(vpath)
	if not _active_assets.has(vpath):
		return
	var res: Resource = _active_assets[vpath] as Resource
	_active_assets.erase(vpath)
	if _grace_sec > 0.0 and res != null:
		var now_sec: float = float(Time.get_ticks_msec()) / 1000.0
		_grace_cache[vpath] = {"asset": res, "expire": now_sec + _grace_sec, "group": gstr}
	elif _asset_releaser_cb.is_valid():
		_asset_releaser_cb.call(vpath)


static func _trim_expired_grace() -> void:
	if _grace_cache.is_empty():
		return
	var now_sec: float = float(Time.get_ticks_msec()) / 1000.0
	for k: Variant in _grace_cache.keys():
		var rec: Dictionary = _grace_cache[k] as Dictionary
		if now_sec >= float(rec.get("expire", 0.0)):
			_grace_cache.erase(k)
			if _asset_releaser_cb.is_valid():
				_asset_releaser_cb.call(str(k))


static func _can_unmount_group(gid: String) -> bool:
	if gid == "base" or _locked_code_groups.has(gid) or int(_group_refs.get(gid, 0)) > 0:
		return false
	var meta: Dictionary = _catalog.get_group_meta(gid)
	if meta.is_empty() or bool(meta.get("ship_in_base", false)) or bool(meta.get("allow_scripts", true)):
		return false
	return true


static func _execute_group_unmount(gid: String) -> bool:
	for k: Variant in _grace_cache.keys():
		var rec: Dictionary = _grace_cache[k] as Dictionary
		if str(rec.get("group", "")) == gid:
			_grace_cache.erase(k)
			if _asset_releaser_cb.is_valid():
				_asset_releaser_cb.call(str(k))
	if _play_mode == AddressableEnums.PlayMode.PACKED and _unmount_group_cb.is_valid():
		if not bool(_unmount_group_cb.call(StringName(gid))):
			return false
	_mounted_groups.erase(gid)
	return true
#endregion
