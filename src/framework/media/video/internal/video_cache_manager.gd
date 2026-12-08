class_name VideoCacheManager
extends RefCounted

## 沙盒视频实体化缓存与容量治理器。
##
## 定位：归属 framework/media/video/internal，管理封包内视频资源向 user://cache/video 的按需实体化、LRU 容量裁剪与播完即焚清理。
## 核心流程：resolve_playable_path 物化封包资源并刷新活跃时间戳 -> prune_cache 超预算按 LRU 驱逐非活跃文件 -> purge_transient_artifacts 清理残片。
## 依赖边界：仅依赖 SandboxFS、FileIO 后缀常量与 Result。

## 视频实体化沙盒缓存目录。
const VIDEO_CACHE_DIR: String = SandboxFS.USER_VIDEO_CACHE_DIR
## 默认沙盒视频缓存容量预算上限，128 MB。
const DEFAULT_MAX_CACHE_BYTES: int = 134217728

var _cache_access_ticks: Dictionary = {}
var _active_cache_virtual_path: String = ""


## 初始化缓存治理器，清理异常中断残片并执行容量裁剪。
func setup() -> void:
	purge_transient_artifacts()
	prune_cache(DEFAULT_MAX_CACHE_BYTES)


## 销毁缓存治理器，释放活跃路径占用并执行容量裁剪。
func dispose() -> void:
	_active_cache_virtual_path = ""
	prune_cache(DEFAULT_MAX_CACHE_BYTES)


## 将封包虚拟路径解析或物化为原生解码器可读的物理路径。
func resolve_playable_path(file_path: String) -> String:
	var clean_path := file_path.strip_edges().replace("\\", "/")
	var mat_res := SandboxFS.materialize_res_file(clean_path, VIDEO_CACHE_DIR)
	if mat_res.is_ok():
		if clean_path.begins_with("res://"):
			var cache_virtual := SandboxFS.get_materialized_cache_path(clean_path, VIDEO_CACHE_DIR)
			_active_cache_virtual_path = cache_virtual
			_cache_access_ticks[cache_virtual] = Time.get_ticks_msec()
			prune_cache(DEFAULT_MAX_CACHE_BYTES, true)
		return str(mat_res.value)
	return clean_path


## 清除当前活跃缓存路径占用标记。
func release_active_path() -> void:
	_active_cache_virtual_path = ""


## 淘汰指定源路径或缓存路径对应的沙盒实体化缓存文件。
func evict_cached_file(file_path: String, is_playing_active: bool = false) -> Result:
	var clean_path := file_path.strip_edges().replace("\\", "/")
	if clean_path.is_empty():
		return Result.ok()
	var cache_virtual := (
		clean_path
		if clean_path.begins_with(VIDEO_CACHE_DIR)
		else SandboxFS.get_materialized_cache_path(clean_path, VIDEO_CACHE_DIR)
	)
	if cache_virtual.is_empty():
		return Result.ok()

	_cache_access_ticks.erase(cache_virtual)
	if _active_cache_virtual_path == cache_virtual and not is_playing_active:
		_active_cache_virtual_path = ""
	return SandboxFS.remove_entry(cache_virtual)


## 按最大容量预算裁剪沙盒视频缓存目录。
func prune_cache(max_bytes: int = DEFAULT_MAX_CACHE_BYTES, preserve_active: bool = true) -> Result:
	purge_transient_artifacts()
	if not SandboxFS.dir_exists(VIDEO_CACHE_DIR):
		return Result.ok(0)

	var file_paths := SandboxFS.list_file_paths(VIDEO_CACHE_DIR, true, false)
	if file_paths.is_empty():
		return Result.ok(0)

	var budget := maxi(0, max_bytes)
	var total_bytes := 0
	var candidates: Array[Dictionary] = []
	var active_virtual := _active_cache_virtual_path if preserve_active else ""

	for path: String in file_paths:
		var size := maxi(0, SandboxFS.get_file_size(path))
		total_bytes += size
		if not active_virtual.is_empty() and path == active_virtual:
			continue
		var tick: int = int(_cache_access_ticks.get(path, SandboxFS.get_modified_time(path) * 1000))
		candidates.append({"path": path, "size": size, "tick": tick})

	if total_bytes <= budget:
		return Result.ok(total_bytes)

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["tick"]) < int(b["tick"])
	)

	for entry: Dictionary in candidates:
		if total_bytes <= budget:
			break
		var entry_path: String = str(entry["path"])
		var entry_size: int = int(entry["size"])
		if SandboxFS.remove_entry(entry_path).is_ok():
			total_bytes = maxi(0, total_bytes - entry_size)
			_cache_access_ticks.erase(entry_path)

	return Result.ok(total_bytes)


## 清理沙盒视频缓存目录下的缓存文件，可选保留当前活跃文件。
func clear_cache(preserve_active: bool = true) -> Result:
	purge_transient_artifacts()
	if not SandboxFS.dir_exists(VIDEO_CACHE_DIR):
		return Result.ok()

	var active_virtual := _active_cache_virtual_path if preserve_active else ""
	for path: String in SandboxFS.list_file_paths(VIDEO_CACHE_DIR, true, false):
		if not active_virtual.is_empty() and path == active_virtual:
			continue
		var rm_res := SandboxFS.remove_entry(path)
		if rm_res.is_err():
			return rm_res
		_cache_access_ticks.erase(path)
	return Result.ok()


## 返回当前沙盒视频缓存目录占用的总字节数。
func get_cache_size_bytes() -> int:
	if not SandboxFS.dir_exists(VIDEO_CACHE_DIR):
		return 0
	var total := 0
	for path: String in SandboxFS.list_file_paths(VIDEO_CACHE_DIR, true, false):
		total += maxi(0, SandboxFS.get_file_size(path))
	return total


## 清理异常中断遗留在缓存目录中的临时文件。
func purge_transient_artifacts() -> void:
	if not SandboxFS.dir_exists(VIDEO_CACHE_DIR):
		return
	for path: String in SandboxFS.list_file_paths(VIDEO_CACHE_DIR, false, false):
		if path.ends_with(FileIO.TMP_SUFFIX) or path.ends_with(FileIO.SWAP_SUFFIX):
			SandboxFS.remove_entry(path)
