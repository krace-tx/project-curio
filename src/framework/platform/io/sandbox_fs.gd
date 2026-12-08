class_name SandboxFS
extends RefCounted

## 本地沙盒路径拓扑、目录树管理、安全文件条目操作与 .spck 资源实体化底层门面。[br]
##
## 定位：归属 platform/io 外部通道层，是全工程唯一允许直接调用 DirAccess 与 ResourceLoader.list_directory 的受控门禁收口点。[br]
## 核心流程：统一校验读写卷边界 -> 执行原子条目替换/流式复制/目录树操作 -> 为外部插件提供 res:// 实体化缓存路径。[br]
## 依赖边界：仅依赖 Result、FrameworkError 与引擎 FileAccess/DirAccess/ResourceLoader，零上层服务依赖。

#region Constants & Error Codes

## 流式分块复制缓冲区大小 64 KB
const CHUNK_SIZE: int = 65536
## 原子写入临时文件后缀
const TMP_SUFFIX: String = ".tmp"
## 跨平台覆盖重命名时的安全回滚备份后缀
const SWAP_SUFFIX: String = ".swap_bak"

## 一级沙盒分区：设备级本地配置区
const USER_CONFIG_DIR: String = "user://config"
## 一级沙盒分区：玩家核心存档区
const USER_SAVES_DIR: String = "user://saves"
## 一级沙盒分区：可安全清空的衍生缓存区
const USER_CACHE_DIR: String = "user://cache"
## 一级沙盒分区：瞬态事务与下载中转区
const USER_TMP_DIR: String = "user://tmp"
## 一级沙盒分区：诊断与崩溃日志区
const USER_LOGS_DIR: String = "user://logs"

## 二级基建缓存目录：封包资源按需实体化目录
const USER_RES_CACHE_DIR: String = "user://cache/res"
## 二级基建缓存目录：视频流式预热与实体化目录
const USER_VIDEO_CACHE_DIR: String = "user://cache/video"
## 二级基建缓存目录：HTTP 静态资源本地缓存目录
const USER_NET_CACHE_DIR: String = "user://cache/net"
## 二级基建中转目录：远端存储流式下载中转目录
const USER_STORAGE_TMP_DIR: String = "user://tmp/storage"
## 二级基建日志目录：崩溃快照日志归档目录
const USER_CRASH_LOGS_DIR: String = "user://logs/crash"

## 路径为空错误码
const ERR_EMPTY_PATH: String = "File.EmptyPath"
## 路径非法错误码
const ERR_INVALID_PATH: String = "File.InvalidPath"
## 只读卷拒绝写入错误码
const ERR_READ_ONLY: String = "File.ReadOnly"
## 目标不存在错误码
const ERR_NOT_FOUND: String = "File.NotFound"
## 句柄打开失败错误码
const ERR_OPEN_FAILED: String = "File.OpenFailed"
## 底层读写或系统调用失败错误码
const ERR_IO_ERROR: String = "File.IOError"
## 目录创建删除或遍历失败错误码
const ERR_DIR_FAILED: String = "File.DirectoryFailed"

#endregion


#region Public API - Path Guards & Metadata

## 校验读取路径非空且物理或虚拟文件存在。[br]
## [param filepath] 待校验的读取路径。
static func validate_read_path(filepath: String) -> Result:
	if filepath.is_empty():
		return Result.err_ex(ERR_EMPTY_PATH, "Read failed: path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	if not FileAccess.file_exists(filepath):
		return Result.err_ex(ERR_NOT_FOUND, "Read failed: file not found: %s." % filepath, {"path": filepath}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)
	return Result.ok()


## 校验写入路径非空且在导出态拦截对只读 res:// 卷的写入。[br]
## [param filepath] 待校验的写入路径。
static func validate_write_path(filepath: String) -> Result:
	if filepath.is_empty():
		return Result.err_ex(ERR_EMPTY_PATH, "Write failed: path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	if filepath.begins_with("res://") and not OS.has_feature("editor"):
		return Result.err_ex(
			ERR_READ_ONLY,
			"Write failed: res:// volume is read-only in exported builds: %s." % filepath,
			{"path": filepath},
			false,
			ERR_FILE_NO_PERMISSION,
			FrameworkError.CATEGORY_IO
		)
	return Result.ok()


## 判断两个虚拟或物理路径是否指向同一目标位置。[br]
## [param path_a] 第一个路径。[br]
## [param path_b] 第二个路径。
static func is_same_path(path_a: String, path_b: String) -> bool:
	if path_a == path_b:
		return true
	var norm_a: String = globalize_path(path_a).simplify_path()
	var norm_b: String = globalize_path(path_b).simplify_path()
	if OS.get_name() == "Windows" or OS.get_name() == "macOS":
		return norm_a.to_lower() == norm_b.to_lower()
	return norm_a == norm_b


## 将 Godot 引擎 Error 包装为携带诊断上下文与可重试推导的标准 [Result]。[br]
## [param code] 标准错误码。[br]
## [param message] 错误描述。[br]
## [param godot_err] 引擎原生错误枚举。[br]
## [param context] 附加诊断上下文字典。
static func err_from_godot(
	code: String,
	message: String,
	godot_err: Error,
	context: Dictionary = {}
) -> Result:
	var ctx: Dictionary = context.duplicate()
	ctx["godot_err"] = int(godot_err)
	ctx["godot_err_str"] = error_string(godot_err)
	var retryable: bool = (godot_err == ERR_BUSY or godot_err == ERR_LOCKED or godot_err == ERR_TIMEOUT)
	var category: StringName = FrameworkError.CATEGORY_NOT_FOUND if godot_err == ERR_FILE_NOT_FOUND else FrameworkError.CATEGORY_IO
	return Result.err_ex(code, "%s err=%d %s" % [message, godot_err, error_string(godot_err)], ctx, retryable, godot_err, category)


## 判断指定路径的物理或虚拟文件是否存在。[br]
## [param filepath] 文件路径。
static func file_exists(filepath: String) -> bool:
	if filepath.is_empty():
		return false
	return FileAccess.file_exists(filepath)


## 判断文件或导出包内已编译资源是否存在，兼容 .remap 与 .ctex 重映射资产。[br]
## [param filepath] 文件或资源路径。
static func resource_or_file_exists(filepath: String) -> bool:
	if filepath.is_empty():
		return false
	if FileAccess.file_exists(filepath):
		return true
	return filepath.begins_with("res://") and ResourceLoader.exists(filepath)


## 判断指定目录是否存在；加密 .spck 归档中对 res:// 目录返回 false。[br]
## [param dirpath] 目录路径。
static func dir_exists(dirpath: String) -> bool:
	if dirpath.is_empty():
		return false
	if DirAccess.dir_exists_absolute(dirpath): # @spck:allow
		return true
	if dirpath.begins_with("res://"):
		return not ResourceLoader.list_directory(_normalize_res_dir(dirpath)).is_empty() # @spck:allow
	return false


## 零拷贝获取文件字节大小，不存在或无法打开时返回 -1。[br]
## [param filepath] 文件路径。
static func get_file_size(filepath: String) -> int:
	if filepath.is_empty() or not FileAccess.file_exists(filepath):
		return -1
	var file: FileAccess = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return -1
	var size: int = int(file.get_length())
	file.close()
	return size


## 获取文件最后修改的 Unix 秒级时间戳，不存在时返回 0。[br]
## [param filepath] 文件路径。
static func get_modified_time(filepath: String) -> int:
	if filepath.is_empty() or not FileAccess.file_exists(filepath):
		return 0
	return int(FileAccess.get_modified_time(filepath))


## 将 res:// 或 user:// 虚拟路径解析为操作系统原生绝对路径。[br]
## [param filepath] 虚拟或绝对路径。
static func globalize_path(filepath: String) -> String:
	if filepath.is_empty():
		return ""
	if filepath.begins_with("res://") or filepath.begins_with("user://"):
		return ProjectSettings.globalize_path(filepath) # @spck:allow
	return filepath


## 计算 res:// 封包内文件在目标缓存目录下的确定性实体化虚拟路径。[br]
## [param file_path] 原始资源路径。[br]
## [param cache_dir] 目标沙盒缓存目录，默认 USER_RES_CACHE_DIR。
static func get_materialized_cache_path(
	file_path: String,
	cache_dir: String = USER_RES_CACHE_DIR
) -> String:
	var clean_path: String = file_path.strip_edges().replace("\\", "/")
	if clean_path.is_empty():
		return ""
	var ext: String = clean_path.get_extension()
	var cache_name: String = clean_path.md5_text() + ("." + ext if not ext.is_empty() else "")
	return cache_dir.path_join(cache_name)


## 将 res:// 封包内文件按需流式实体化为操作系统可直接读取的物理文件路径。[br]
## [param file_path] 原始虚拟或物理路径。[br]
## [param cache_dir] 实体化落盘缓存目录，默认 USER_RES_CACHE_DIR。
static func materialize_res_file(
	file_path: String,
	cache_dir: String = USER_RES_CACHE_DIR
) -> Result:
	if file_path.is_empty():
		return Result.err_ex(ERR_EMPTY_PATH, "Materialize failed: file_path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	if not file_path.begins_with("res://") and not file_path.begins_with("user://"):
		return Result.ok(file_path)

	var global_path: String = ProjectSettings.globalize_path(file_path) # @spck:allow
	if FileAccess.file_exists(global_path):
		return Result.ok(global_path)

	if not file_path.begins_with("res://"):
		return Result.err_ex(ERR_NOT_FOUND, "Materialize failed: file not found at '%s'." % file_path, {"path": file_path}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)

	var cache_virtual: String = get_materialized_cache_path(file_path, cache_dir)
	var cache_absolute: String = ProjectSettings.globalize_path(cache_virtual) # @spck:allow
	var expected_size: int = get_file_size(file_path)

	if FileAccess.file_exists(cache_absolute):
		var cached_size: int = get_file_size(cache_virtual)
		if cached_size > 0 and (expected_size <= 0 or cached_size == expected_size):
			return Result.ok(cache_absolute)

	var copy_res: Result = stream_copy_file(file_path, cache_virtual)
	if copy_res.is_err():
		return copy_res

	return Result.ok(cache_absolute)

#endregion


#region Public API - File Entry Operations

## 幂等删除指定路径文件，目标不存在时直接返回成功。[br]
## [param filepath] 待删除文件路径。
static func remove_entry(filepath: String) -> Result:
	var guard: Result = validate_write_path(filepath)
	if guard.is_err():
		return guard

	if not FileAccess.file_exists(filepath):
		return Result.ok()

	var err: Error = DirAccess.remove_absolute(filepath) # @spck:allow
	if err != OK:
		return err_from_godot(ERR_IO_ERROR, "Delete failed: cannot remove '%s'." % filepath, err, {"path": filepath})

	return Result.ok()


## 复制文件并在跨虚拟卷场景下自动降级为 64 KB 流式分块复制。[br]
## [param src_path] 源文件路径。[br]
## [param dst_path] 目标文件路径。
static func copy_entry(src_path: String, dst_path: String) -> Result:
	var read_guard: Result = validate_read_path(src_path)
	if read_guard.is_err():
		return read_guard
	var write_guard: Result = validate_write_path(dst_path)
	if write_guard.is_err():
		return write_guard

	if is_same_path(src_path, dst_path):
		return Result.ok()

	var dir_res: Result = ensure_dir_exists(dst_path.get_base_dir())
	if dir_res.is_err():
		return dir_res

	if not src_path.begins_with("res://") or OS.has_feature("editor"):
		var err: Error = DirAccess.copy_absolute(src_path, dst_path) # @spck:allow
		if err == OK:
			return Result.ok()

	return stream_copy_file(src_path, dst_path)


## 安全重命名或移动文件，内置同路径短路与跨平台 Swap 回滚替换保护。[br]
## [param src_path] 源文件路径。[br]
## [param dst_path] 目标文件路径。
static func rename_entry(src_path: String, dst_path: String) -> Result:
	var src_guard: Result = validate_write_path(src_path)
	if src_guard.is_err():
		return src_guard
	var dst_guard: Result = validate_write_path(dst_path)
	if dst_guard.is_err():
		return dst_guard

	if not FileAccess.file_exists(src_path):
		return Result.err_ex(ERR_NOT_FOUND, "Rename failed: source file not found: '%s'." % src_path, {"src": src_path, "dst": dst_path}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)

	if is_same_path(src_path, dst_path):
		return Result.ok()

	var dir_res: Result = ensure_dir_exists(dst_path.get_base_dir())
	if dir_res.is_err():
		return dir_res

	if not FileAccess.file_exists(dst_path):
		var direct_err: Error = DirAccess.rename_absolute(src_path, dst_path) # @spck:allow
		if direct_err != OK:
			return err_from_godot(ERR_IO_ERROR, "Rename failed: from '%s' to '%s'." % [src_path, dst_path], direct_err, {"src": src_path, "dst": dst_path})
		return Result.ok()

	return _replace_existing_entry(src_path, dst_path)


## 使用 64 KB 恒定分块流式复制文件至临时目标后执行原子替换。[br]
## [param src_path] 源文件路径。[br]
## [param dst_path] 目标文件路径。
static func stream_copy_file(src_path: String, dst_path: String) -> Result:
	var dir_res: Result = ensure_dir_exists(dst_path.get_base_dir())
	if dir_res.is_err():
		return dir_res

	var src: FileAccess = FileAccess.open(src_path, FileAccess.READ)
	if src == null:
		return err_from_godot(ERR_OPEN_FAILED, "Copy failed: cannot open source '%s'." % src_path, FileAccess.get_open_error(), {"src": src_path, "dst": dst_path})

	var tmp_dst: String = dst_path + TMP_SUFFIX
	var dst: FileAccess = FileAccess.open(tmp_dst, FileAccess.WRITE)
	if dst == null:
		src.close()
		return err_from_godot(ERR_OPEN_FAILED, "Copy failed: cannot open destination '%s'." % tmp_dst, FileAccess.get_open_error(), {"src": src_path, "dst": dst_path})

	var pump_err: Error = _pump_stream_chunks(src, dst)
	src.close()
	dst.close()

	if pump_err != OK:
		remove_entry(tmp_dst)
		return err_from_godot(ERR_IO_ERROR, "Copy failed: stream transfer interrupted from '%s' to '%s'." % [src_path, dst_path], pump_err, {"src": src_path, "dst": dst_path})

	var rename_res: Result = rename_entry(tmp_dst, dst_path)
	if rename_res.is_err():
		remove_entry(tmp_dst)
		return rename_res

	return Result.ok()

#endregion


#region Public API - Directory Lifecycle & Traversal

## 递归确保指定目录存在。[br]
## [param dirpath] 目录路径。
static func ensure_dir_exists(dirpath: String) -> Result:
	if dirpath.is_empty() or dirpath == "res://" or dirpath == "user://":
		return Result.ok()

	var guard: Result = validate_write_path(dirpath)
	if guard.is_err():
		return guard

	if not DirAccess.dir_exists_absolute(dirpath): # @spck:allow
		var err: Error = DirAccess.make_dir_recursive_absolute(dirpath) # @spck:allow
		if err != OK:
			return err_from_godot(ERR_DIR_FAILED, "Create directory failed: '%s'." % dirpath, err, {"path": dirpath})

	return Result.ok()


## 清空指定目录下全部文件与子目录并保留目录自身，不存在时幂等成功。[br]
## [param dirpath] 待清空目录路径。
static func clear_dir(dirpath: String) -> Result:
	var guard: Result = validate_write_path(dirpath)
	if guard.is_err():
		return guard

	if not DirAccess.dir_exists_absolute(dirpath): # @spck:allow
		return Result.ok()

	var dir: DirAccess = DirAccess.open(dirpath) # @spck:allow
	if dir == null:
		return err_from_godot(ERR_DIR_FAILED, "Clear directory failed: cannot open '%s'." % dirpath, DirAccess.get_open_error(), {"path": dirpath}) # @spck:allow

	for file_name in dir.get_files():
		var rm_res: Result = remove_entry(dirpath.path_join(file_name))
		if rm_res.is_err():
			return rm_res

	for subdir_name in dir.get_directories():
		var sub_res: Result = remove_dir_recursive(dirpath.path_join(subdir_name))
		if sub_res.is_err():
			return sub_res

	return Result.ok()


## 递归删除目录及其全部内容，内置防呆拦截 user:// 与 res:// 根卷。[br]
## [param dirpath] 待删除目录路径。
static func remove_dir_recursive(dirpath: String) -> Result:
	var clean_dir: String = dirpath.strip_edges().trim_suffix("/")
	if clean_dir.is_empty() or clean_dir == "user:" or clean_dir == "res:":
		return Result.err_ex(ERR_INVALID_PATH, "Remove directory refused: cannot delete root volume '%s'." % dirpath, {"path": dirpath}, false, null, FrameworkError.CATEGORY_PARAM)

	var clear_res: Result = clear_dir(dirpath)
	if clear_res.is_err():
		return clear_res

	if DirAccess.dir_exists_absolute(dirpath): # @spck:allow
		var err: Error = DirAccess.remove_absolute(dirpath) # @spck:allow
		if err != OK:
			return err_from_godot(ERR_DIR_FAILED, "Remove directory failed: cannot remove '%s'." % dirpath, err, {"path": dirpath})

	return Result.ok()


## 显式返回 [Result] 的目录文件扫描算子，用于区分空目录与缺失目录。[br]
## [param dir_path] 目标沙盒或物理目录路径。[br]
## [param exclude_import] 是否过滤 Godot 伴生文件。[br]
## [param recursive] 是否递归扫描子目录。[br]
## [param extensions] 可选扩展名白名单，不含点号。
static func scan_files(
	dir_path: String,
	exclude_import: bool = true,
	recursive: bool = false,
	extensions: PackedStringArray = PackedStringArray()
) -> Result:
	if dir_path.is_empty():
		return Result.err_ex(ERR_EMPTY_PATH, "Scan directory failed: dir_path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	if not dir_exists(dir_path):
		return Result.err_ex(ERR_NOT_FOUND, "Scan directory failed: directory not found '%s'." % dir_path, {"path": dir_path}, false, ERR_FILE_NOT_FOUND, FrameworkError.CATEGORY_NOT_FOUND)

	var out: Array[String] = []
	_collect_files_internal(dir_path, "", exclude_import, recursive, extensions, out)
	out.sort()
	return Result.ok(out)


## 列举沙盒目录下文件名并按字典序排序，加密 .spck 归档内不对 res:// 可用。[br]
## [param dir_path] 目标目录路径。[br]
## [param exclude_import] 是否过滤引擎伴生文件。
static func list_files(dir_path: String, exclude_import: bool = true) -> Array[String]:
	if dir_path.is_empty():
		return []
	var out: Array[String] = []
	_collect_files_internal(dir_path, "", exclude_import, false, PackedStringArray(), out)
	out.sort()
	return out


## 列举沙盒目录下文件完整路径，支持递归与扩展名过滤。[br]
## [param dir_path] 目标目录路径。[br]
## [param exclude_import] 是否过滤引擎伴生文件。[br]
## [param recursive] 是否递归遍历。[br]
## [param extensions] 可选扩展名白名单。
static func list_file_paths(
	dir_path: String,
	exclude_import: bool = true,
	recursive: bool = false,
	extensions: PackedStringArray = PackedStringArray()
) -> Array[String]:
	if dir_path.is_empty():
		return []
	var rel_files: Array[String] = []
	_collect_files_internal(dir_path, "", exclude_import, recursive, extensions, rel_files)
	rel_files.sort()

	var paths: Array[String] = []
	paths.resize(rel_files.size())
	for i in rel_files.size():
		paths[i] = dir_path.path_join(rel_files[i])
	return paths


## 列举沙盒目录下子目录名并按字典序排序。[br]
## [param dir_path] 目标目录路径。
static func list_subdirs(dir_path: String) -> Array[String]:
	if dir_path.is_empty():
		return []
	if dir_path.begins_with("res://"):
		return _list_res_subdirs(dir_path)

	var subdirs: Array[String] = []
	var dir: DirAccess = DirAccess.open(dir_path) # @spck:allow
	if dir == null:
		return subdirs

	subdirs.assign(dir.get_directories())
	subdirs.sort()
	return subdirs

#endregion


#region Internal Helpers

## 对已存在目标执行优先 POSIX 原子覆盖、失败回退 Swap 回滚的替换协议。
static func _replace_existing_entry(src_path: String, dst_path: String) -> Result:
	if DirAccess.rename_absolute(src_path, dst_path) == OK: # @spck:allow
		return Result.ok()

	var swap_path: String = dst_path + SWAP_SUFFIX
	if FileAccess.file_exists(swap_path):
		DirAccess.remove_absolute(swap_path) # @spck:allow

	var backup_err: Error = DirAccess.rename_absolute(dst_path, swap_path) # @spck:allow
	if backup_err != OK:
		return err_from_godot(ERR_IO_ERROR, "Rename failed: target '%s' cannot be replaced." % dst_path, backup_err, {"src": src_path, "dst": dst_path})

	var promote_err: Error = DirAccess.rename_absolute(src_path, dst_path) # @spck:allow
	if promote_err != OK:
		# 新文件就位失败时立即回滚原目标，保证目标数据零丢失
		DirAccess.rename_absolute(swap_path, dst_path) # @spck:allow
		return err_from_godot(ERR_IO_ERROR, "Rename failed: rolled back target '%s'." % dst_path, promote_err, {"src": src_path, "dst": dst_path})

	DirAccess.remove_absolute(swap_path) # @spck:allow
	return Result.ok()


## 按固定块大小将源句柄全部字节写入目标句柄并校验两端流状态。
static func _pump_stream_chunks(src: FileAccess, dst: FileAccess) -> Error:
	var remaining: int = src.get_length()
	var io_ok: bool = true
	while remaining > 0:
		var step: int = mini(remaining, CHUNK_SIZE)
		var chunk: PackedByteArray = src.get_buffer(step)
		if chunk.size() != step or not dst.store_buffer(chunk):
			io_ok = false
			break
		remaining -= step

	dst.flush()
	var src_err: Error = src.get_error()
	var dst_err: Error = dst.get_error()
	if not io_ok:
		return dst_err if dst_err != OK else (src_err if src_err != OK else ERR_FILE_CANT_WRITE)
	if dst_err != OK:
		return dst_err
	if src_err != OK and src_err != ERR_FILE_EOF:
		return src_err
	return OK


## 判断文件名是否为 Godot 编译期伴生元数据文件。
static func _is_engine_sidecar_file(file_name: String) -> bool:
	return file_name.ends_with(".import") or file_name.ends_with(".remap") or file_name.ends_with(".uid")


## 检查文件名扩展名是否命中白名单。
static func _matches_extensions(file_name: String, extensions: PackedStringArray) -> bool:
	if extensions.is_empty():
		return true
	var ext: String = file_name.get_extension().to_lower()
	for allowed in extensions:
		if ext == allowed.trim_prefix(".").to_lower():
			return true
	return false


## 递归收集目录下的符合条件文件相对路径。
static func _collect_files_internal(
	root_dir: String,
	rel_prefix: String,
	exclude_import: bool,
	recursive: bool,
	extensions: PackedStringArray,
	out_files: Array[String]
) -> void:
	var current_dir: String = root_dir if rel_prefix.is_empty() else root_dir.path_join(rel_prefix)
	var entries: Array[String] = _list_res_files(current_dir, exclude_import) if current_dir.begins_with("res://") else _list_os_files(current_dir, exclude_import)

	for file_name in entries:
		if not _matches_extensions(file_name, extensions):
			continue
		out_files.append(file_name if rel_prefix.is_empty() else rel_prefix.path_join(file_name))

	if not recursive:
		return

	var subdirs: Array[String] = _list_res_subdirs(current_dir) if current_dir.begins_with("res://") else _list_os_subdirs(current_dir)
	for subdir in subdirs:
		var next_prefix: String = subdir if rel_prefix.is_empty() else rel_prefix.path_join(subdir)
		_collect_files_internal(root_dir, next_prefix, exclude_import, true, extensions, out_files)


## 规范化 res:// 目录尾斜杠以匹配 ResourceLoader.list_directory 约定。
static func _normalize_res_dir(dir_path: String) -> String:
	return dir_path if dir_path.ends_with("/") else dir_path + "/"


## 列举 res:// 目录下文件名。
static func _list_res_files(dir_path: String, exclude_import: bool) -> Array[String]:
	var file_names: Array[String] = []
	for entry: String in ResourceLoader.list_directory(_normalize_res_dir(dir_path)): # @spck:allow
		if entry.ends_with("/"):
			continue
		if exclude_import and _is_engine_sidecar_file(entry):
			continue
		file_names.append(entry)
	file_names.sort()
	return file_names


## 列举操作系统或 user:// 目录下文件名。
static func _list_os_files(dir_path: String, exclude_import: bool) -> Array[String]:
	var file_names: Array[String] = []
	var dir: DirAccess = DirAccess.open(dir_path) # @spck:allow
	if dir == null:
		return file_names

	for file_name: String in dir.get_files():
		if exclude_import and _is_engine_sidecar_file(file_name):
			continue
		file_names.append(file_name)
	file_names.sort()
	return file_names


## 列举 res:// 目录下子目录名。
static func _list_res_subdirs(dir_path: String) -> Array[String]:
	var subdirs: Array[String] = []
	for entry: String in ResourceLoader.list_directory(_normalize_res_dir(dir_path)): # @spck:allow
		if not entry.ends_with("/"):
			continue
		subdirs.append(entry.trim_suffix("/"))
	subdirs.sort()
	return subdirs


## 列举操作系统或 user:// 目录下子目录名。
static func _list_os_subdirs(dir_path: String) -> Array[String]:
	var subdirs: Array[String] = []
	var dir: DirAccess = DirAccess.open(dir_path) # @spck:allow
	if dir == null:
		return subdirs
	subdirs.assign(dir.get_directories())
	subdirs.sort()
	return subdirs

#endregion
