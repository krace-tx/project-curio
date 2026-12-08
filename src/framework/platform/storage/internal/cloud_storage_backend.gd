class_name CloudStorageBackend
extends RefCounted

## 强类型云盘同步后端，支持 HTTP 远端存档接口与 Steam Cloud 双通道。
##
## 定位：归属 framework/platform/storage/internal，按强类型 StorageItem 执行云端拉取与推送，彻底取代弱类型 kwargs 驱动。
## 核心流程：识别 steam:// 协议或自建 HTTP URL -> 双通道镜像备份或自动降级至 Steam Cloud -> 返回统一解码载荷。
## 依赖边界：仅依赖 BaseStorageSystem、StorageItem、BaseNetworkClient、FileIO、SandboxFS 与 Result。

#region Constants
## Steam Cloud 路由协议前缀。
const STEAM_SCHEME_PREFIX: String = "steam://"
## GodotSteam 引擎单例名称。
const _STEAM_SINGLETON_NAME: String = "Steam"
#endregion

#region State
## 可选注入的网络客户端服务。
var _network_service: BaseNetworkClient = null
## 临时下载文件递增序号。
var _temp_seq: int = 0
#endregion


#region Lifecycle
func _init(network_service: BaseNetworkClient = null) -> void:
	_network_service = network_service


## 更新网络客户端依赖。
func set_network_service(network_service: BaseNetworkClient) -> void:
	_network_service = network_service
#endregion


#region Strongly-Typed Cloud Sync
## 检测当前运行时 Steam Cloud 是否可用且处于开启状态。
func is_steam_cloud_available() -> bool:
	return _get_steam_cloud_singleton() != null


## 按 StorageItem 强类型配置从 HTTP 云端或 Steam Cloud 拉取数据。
func pull_async(item: StorageItem) -> Result:
	var url := item.remote_url.strip_edges()
	var steam_file := item.steam_cloud_file.strip_edges()
	var payload_type := item.payload_type.to_upper()

	if url.begins_with(STEAM_SCHEME_PREFIX):
		var target_file := url.trim_prefix(STEAM_SCHEME_PREFIX).strip_edges()
		return _read_steam_cloud(target_file if not target_file.is_empty() else steam_file, payload_type)

	if url.is_empty():
		if not steam_file.is_empty():
			return _read_steam_cloud(steam_file, payload_type)
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Cloud pull failed: remote_url and steam_cloud_file are empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	var http_res := await _read_http_async(item, url, payload_type)
	if http_res.is_ok():
		return http_res
	if not steam_file.is_empty():
		var steam_res := _read_steam_cloud(steam_file, payload_type)
		if steam_res.is_ok():
			return steam_res
	return http_res


## 按 StorageItem 强类型配置向 HTTP 云端或 Steam Cloud 推送数据。
func push_async(item: StorageItem, data: Variant) -> Result:
	var url := item.remote_url.strip_edges()
	var steam_file := item.steam_cloud_file.strip_edges()
	var payload_type := item.payload_type.to_upper()

	if url.begins_with(STEAM_SCHEME_PREFIX):
		var target_file := url.trim_prefix(STEAM_SCHEME_PREFIX).strip_edges()
		return _write_steam_cloud(target_file if not target_file.is_empty() else steam_file, data, payload_type)

	if url.is_empty():
		if not steam_file.is_empty():
			return _write_steam_cloud(steam_file, data, payload_type)
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Cloud push failed: remote_url and steam_cloud_file are empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	var steam_synced := false
	if not steam_file.is_empty():
		steam_synced = _write_steam_cloud(steam_file, data, payload_type).is_ok()

	var http_res := await _write_http_async(item, url, data, payload_type)
	if http_res.is_ok() or not steam_synced:
		return http_res
	return Result.ok()
#endregion


#region Internal HTTP Transport
func _read_http_async(item: StorageItem, url: String, payload_type: String) -> Result:
	if _network_service == null:
		return Result.err_ex(BaseStorageSystem.ERR_REMOTE_UNAVAILABLE, "Cloud pull failed: NetworkClient is not available.", {"url": url}, false, null, FrameworkError.CATEGORY_STATE)

	if payload_type == "FILE":
		var save_path := item.disk_path.strip_edges()
		var is_temp := save_path.is_empty()
		if is_temp:
			_temp_seq += 1
			SandboxFS.ensure_dir_exists(SandboxFS.USER_STORAGE_TMP_DIR)
			save_path = "%s/cloud_dl_%d_%d.tmp" % [SandboxFS.USER_STORAGE_TMP_DIR, Time.get_ticks_msec(), _temp_seq]
		elif item.use_backup and SandboxFS.file_exists(save_path) and SandboxFS.get_file_size(save_path) > 0:
			SandboxFS.copy_entry(save_path, save_path + DiskStorageDriver.EXT_BAK)

		var dl_task := NetworkDownload.to_file(url, save_path)
		if not item.expected_md5.strip_edges().is_empty():
			dl_task.with_md5(item.expected_md5.strip_edges())
		var dl_res := await _network_service.download_async(dl_task)
		if dl_res.is_err():
			if is_temp:
				SandboxFS.remove_entry(save_path)
			return dl_res
		var bytes_res := FileIO.read_bytes(save_path)
		if is_temp:
			SandboxFS.remove_entry(save_path)
		return bytes_res

	if item.method.to_upper() == "POST":
		return await _network_service.http_post_async(url, {})
	return await _network_service.http_get_async(url, {})


func _write_http_async(item: StorageItem, url: String, data: Variant, payload_type: String) -> Result:
	if _network_service == null:
		return Result.err_ex(BaseStorageSystem.ERR_REMOTE_UNAVAILABLE, "Cloud push failed: NetworkClient is not available.", {"url": url}, false, null, FrameworkError.CATEGORY_STATE)

	if payload_type == "FILE":
		if not (data is PackedByteArray):
			return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Cloud FILE upload expects PackedByteArray.", {"url": url}, false, null, FrameworkError.CATEGORY_PARAM)
		var filename := item.disk_path.get_file() if not item.disk_path.is_empty() else "upload.bin"
		var up_task := NetworkUpload.multipart(url, "file", data as PackedByteArray, filename).with_timeout(15.0)
		return await _network_service.upload_async(up_task)

	var dict_payload: Dictionary = data as Dictionary if data is Dictionary else {"data": data}
	if item.method.to_upper() == "PUT":
		return await _network_service.http_put_async(url, dict_payload)
	return await _network_service.http_post_async(url, dict_payload)
#endregion


#region Internal Steam Cloud Bridge
static func _get_steam_cloud_singleton() -> Object:
	if not Engine.has_singleton(_STEAM_SINGLETON_NAME):
		return null
	var steam: Object = Engine.get_singleton(_STEAM_SINGLETON_NAME)
	if steam == null:
		return null
	if steam.has_method("isSteamRunning") and not bool(steam.call("isSteamRunning")):
		return null
	if steam.has_method("isCloudEnabledForAccount") and not bool(steam.call("isCloudEnabledForAccount")):
		return null
	if steam.has_method("isCloudEnabledForApp") and not bool(steam.call("isCloudEnabledForApp")):
		return null
	return steam


static func _read_steam_cloud(cloud_filename: String, payload_type: String) -> Result:
	if cloud_filename.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Steam Cloud read failed: cloud_filename is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	var steam := _get_steam_cloud_singleton()
	if steam == null:
		return Result.err_ex(BaseStorageSystem.ERR_REMOTE_UNAVAILABLE, "Steam Cloud is unavailable for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, null, FrameworkError.CATEGORY_STATE)
	if steam.has_method("fileExists") and not bool(steam.call("fileExists", cloud_filename)):
		return Result.err_ex(BaseStorageSystem.ERR_NOT_FOUND, "Steam Cloud file does not exist: '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, ERR_DOES_NOT_EXIST, FrameworkError.CATEGORY_NOT_FOUND)
	var file_size: int = int(steam.call("getFileSize", cloud_filename)) if steam.has_method("getFileSize") else 0
	if file_size <= 0 or not steam.has_method("fileRead"):
		return Result.err_ex(BaseStorageSystem.ERR_NOT_FOUND, "Steam Cloud file is empty: '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, ERR_DOES_NOT_EXIST, FrameworkError.CATEGORY_NOT_FOUND)

	var bytes_res := _extract_steam_read_bytes(steam.call("fileRead", cloud_filename, file_size), cloud_filename)
	if bytes_res.is_err():
		return bytes_res
	var raw_bytes := bytes_res.value as PackedByteArray
	if payload_type == "FILE":
		return Result.ok(raw_bytes)
	var parsed: Variant = JSON.parse_string(raw_bytes.get_string_from_utf8())
	if parsed == null or not (parsed is Dictionary or parsed is Array):
		return Result.err_ex(BaseStorageSystem.ERR_PARSE_ERROR, "Steam Cloud JSON parse failed for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, ERR_PARSE_ERROR, FrameworkError.CATEGORY_VALIDATION)
	return Result.ok(parsed)


static func _extract_steam_read_bytes(read_ret: Variant, cloud_filename: String) -> Result:
	var raw_bytes := PackedByteArray()
	if read_ret is Dictionary:
		var ret_dict := read_ret as Dictionary
		if not bool(ret_dict.get("ret", false)):
			return Result.err_ex(BaseStorageSystem.ERR_IO_ERROR, "Steam Cloud fileRead failed for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, true, ERR_FILE_CANT_READ, FrameworkError.CATEGORY_IO)
		var buf_var: Variant = ret_dict.get("buf", PackedByteArray())
		if buf_var is PackedByteArray:
			raw_bytes = buf_var
	elif read_ret is PackedByteArray:
		raw_bytes = read_ret
	if raw_bytes.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_IO_ERROR, "Steam Cloud returned empty buffer for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, ERR_FILE_CORRUPT, FrameworkError.CATEGORY_IO)
	return Result.ok(raw_bytes)


static func _write_steam_cloud(cloud_filename: String, data: Variant, payload_type: String) -> Result:
	if cloud_filename.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Steam Cloud write failed: cloud_filename is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)
	var steam := _get_steam_cloud_singleton()
	if steam == null or not steam.has_method("fileWrite"):
		return Result.err_ex(BaseStorageSystem.ERR_REMOTE_UNAVAILABLE, "Steam Cloud is unavailable for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, false, null, FrameworkError.CATEGORY_STATE)

	var raw_bytes := PackedByteArray()
	if payload_type == "FILE":
		if not (data is PackedByteArray):
			return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Steam Cloud FILE write expects PackedByteArray.", {"cloud_filename": cloud_filename}, false, null, FrameworkError.CATEGORY_PARAM)
		raw_bytes = data as PackedByteArray
	else:
		if not (data is Dictionary or data is Array):
			return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Steam Cloud JSON write expects Dictionary or Array.", {"cloud_filename": cloud_filename}, false, null, FrameworkError.CATEGORY_PARAM)
		raw_bytes = JSON.stringify(data).to_utf8_buffer()

	var ok := bool(steam.call("fileWrite", cloud_filename, raw_bytes, raw_bytes.size()))
	if not ok:
		return Result.err_ex(BaseStorageSystem.ERR_IO_ERROR, "Steam Cloud fileWrite failed for '%s'." % cloud_filename, {"cloud_filename": cloud_filename}, true, ERR_FILE_CANT_WRITE, FrameworkError.CATEGORY_IO)
	return Result.ok()
#endregion
