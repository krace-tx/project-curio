class_name DiskStorageDriver
extends RefCounted

## 本地磁盘事务级原子加密与容灾自愈读写器。
##
## 定位：归属 framework/platform/storage/internal，负责 user:// 本地文件的 JSON 与二进制编解码、ZSTD 压缩、AES-256 加密及 .tmp/.bak 双写自愈。
## 核心流程：写入先落盘 .tmp -> 旧主文件备份至 .bak -> 原子重命名为主文件；读取在主文件损坏时自动从 .bak 恢复。
## 依赖边界：仅依赖 BaseStorageSystem、FileIO、SandboxFS、CryptoCipher、CryptoDigest、ZstdCodec 与 Result。

#region Constants
## 容灾备份文件扩展名。
const EXT_BAK: String = ".bak"
## 事务临时文件扩展名。
const EXT_TMP: String = ".tmp"
## 引擎原生加密容器魔数。
const _GODOT_ENCRYPTED_MAGIC: String = "GDEC"
#endregion

#region State
## 可选注入的结构化日志服务。
var _log_service: BaseFrameworkLogger = null
#endregion


#region Lifecycle
func _init(log_service: BaseFrameworkLogger = null) -> void:
	_log_service = log_service


## 更新日志服务依赖。
func set_log_service(log_service: BaseFrameworkLogger) -> void:
	_log_service = log_service
#endregion


#region Strongly-Typed Operations
## 按强类型参数读取磁盘文件，主文件损坏且启用备份时自动从 .bak 自愈恢复。
func read_item(
	path: String,
	payload_type: String,
	use_backup: bool,
	compressed: bool,
	encryption_key: String,
	allow_plaintext_fallback: bool,
	expected_md5: String
) -> Result:
	var clean_path := path.strip_edges()
	if clean_path.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Disk read failed: path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	var primary_err: Result = null
	if SandboxFS.file_exists(clean_path):
		var primary_res := _read_raw(clean_path, payload_type, compressed, encryption_key, allow_plaintext_fallback, expected_md5)
		if primary_res.is_ok():
			return primary_res
		primary_err = primary_res
		if not use_backup:
			return _wrap_disk_error(primary_res, clean_path)
		_warn("Primary file corrupted, trying backup: %s [%s]" % [clean_path, primary_res.error_message()])

	if use_backup:
		var bak_path := clean_path + EXT_BAK
		if SandboxFS.file_exists(bak_path):
			var bak_res := _read_raw(bak_path, payload_type, compressed, encryption_key, allow_plaintext_fallback, expected_md5)
			if bak_res.is_ok():
				_warn("Self-healing from backup: %s -> %s" % [bak_path, clean_path])
				var heal_res := SandboxFS.copy_entry(bak_path, clean_path)
				if heal_res.is_err():
					_warn("Self-healing copy failed for '%s': %s" % [clean_path, heal_res.error_message()])
				return bak_res
			elif primary_err == null:
				primary_err = bak_res

	if primary_err != null:
		return _wrap_disk_error(primary_err, clean_path)

	return Result.err_ex(
		BaseStorageSystem.ERR_NOT_FOUND,
		"Disk file not found: '%s'." % clean_path,
		{"path": clean_path},
		false,
		ERR_DOES_NOT_EXIST,
		FrameworkError.CATEGORY_NOT_FOUND
	)


## 按强类型参数执行 .tmp 原子写入与 .bak 容灾双写。
func write_item(
	path: String,
	data: Variant,
	payload_type: String,
	use_backup: bool,
	compressed: bool,
	encryption_key: String
) -> Result:
	var clean_path := path.strip_edges()
	if clean_path.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_INVALID_PARAM, "Disk write failed: path is empty.", {}, false, null, FrameworkError.CATEGORY_PARAM)

	if not use_backup:
		var direct_res := _write_raw(clean_path, data, payload_type, compressed, encryption_key, true)
		return _wrap_disk_error(direct_res, clean_path) if direct_res.is_err() else Result.ok()

	var tmp_path := clean_path + EXT_TMP
	var write_res := _write_raw(tmp_path, data, payload_type, compressed, encryption_key, false)
	if write_res.is_err():
		SandboxFS.remove_entry(tmp_path)
		return _wrap_disk_error(write_res, clean_path)

	if SandboxFS.file_exists(clean_path) and SandboxFS.get_file_size(clean_path) > 0:
		var bak_path := clean_path + EXT_BAK
		var bak_res := SandboxFS.copy_entry(clean_path, bak_path)
		if bak_res.is_err():
			_warn("Failed to update backup file '%s': %s" % [bak_path, bak_res.error_message()])

	var rename_res := SandboxFS.rename_entry(tmp_path, clean_path)
	if rename_res.is_err():
		SandboxFS.remove_entry(tmp_path)
		return _wrap_disk_error(rename_res, clean_path)

	return Result.ok()


## 检查主文件或容灾备份文件是否存在。
func has_item(path: String) -> Result:
	var clean_path := path.strip_edges()
	if clean_path.is_empty():
		return Result.ok(false)
	return Result.ok(SandboxFS.file_exists(clean_path) or SandboxFS.file_exists(clean_path + EXT_BAK))


## 幂等删除磁盘主文件、备份文件与临时文件。
func delete_item(path: String) -> Result:
	var clean_path := path.strip_edges()
	if clean_path.is_empty():
		return Result.ok()
	for target_path: String in [clean_path, clean_path + EXT_BAK, clean_path + EXT_TMP]:
		var rm_res := SandboxFS.remove_entry(target_path)
		if rm_res.is_err():
			return _wrap_disk_error(rm_res, target_path)
	return Result.ok()
#endregion


#region Internal Codec Helpers
func _warn(message: String) -> void:
	if _log_service != null:
		_log_service.warn("DiskStorageDriver", message)
	else:
		push_warning("DiskStorageDriver: %s" % message)


func _read_raw(
	path: String,
	payload_type: String,
	compressed: bool,
	enc_key: String,
	allow_plain_fallback: bool,
	expected_md5: String
) -> Result:
	if payload_type.to_upper() == "FILE":
		var clean_md5 := expected_md5.strip_edges()
		if not clean_md5.is_empty():
			var md5_res := FileIO.verify_md5(path, clean_md5)
			if md5_res.is_err():
				return Result.err_ex(
					BaseStorageSystem.ERR_HASH_MISMATCH,
					md5_res.error_message(),
					{"path": path, "expected_md5": clean_md5},
					false,
					md5_res.error,
					FrameworkError.CATEGORY_VALIDATION
				)
		return _read_decoded_bytes(path, enc_key, compressed, allow_plain_fallback)

	if enc_key.is_empty() and not compressed:
		return FileIO.read_json(path)

	var bytes_res := _read_decoded_bytes(path, enc_key, compressed, allow_plain_fallback)
	if bytes_res.is_err():
		return bytes_res

	var raw_bytes: PackedByteArray = bytes_res.value as PackedByteArray
	var text := raw_bytes.get_string_from_utf8().strip_edges()
	if text.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_PARSE_ERROR, "Decoded JSON file '%s' is empty." % path, {"path": path}, false, null, FrameworkError.CATEGORY_VALIDATION)

	var json := JSON.new()
	var parse_err := json.parse(text)
	if parse_err != OK or not (json.data is Dictionary or json.data is Array):
		return Result.err_ex(
			BaseStorageSystem.ERR_PARSE_ERROR,
			"Invalid JSON in '%s' line %d: %s." % [path, json.get_error_line(), json.get_error_message()],
			{"path": path, "line": json.get_error_line()},
			false,
			parse_err,
			FrameworkError.CATEGORY_VALIDATION
		)
	return Result.ok(json.data)


func _write_raw(
	path: String,
	data: Variant,
	payload_type: String,
	compressed: bool,
	enc_key: String,
	atomic: bool
) -> Result:
	if payload_type.to_upper() == "FILE":
		if not (data is PackedByteArray):
			return Result.err_ex(
				BaseStorageSystem.ERR_INVALID_PARAM,
				"Disk FILE write expects PackedByteArray for '%s'." % path,
				{"path": path, "actual_type": type_string(typeof(data))},
				false,
				null,
				FrameworkError.CATEGORY_PARAM
			)
		return _write_encoded_bytes(path, data as PackedByteArray, enc_key, compressed, atomic)

	if not (data is Dictionary or data is Array):
		return Result.err_ex(
			BaseStorageSystem.ERR_INVALID_PARAM,
			"Disk JSON write expects Dictionary or Array for '%s'." % path,
			{"path": path, "actual_type": type_string(typeof(data))},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)
	if enc_key.is_empty() and not compressed:
		return FileIO.write_json(path, data, false, atomic)

	var json_str := JSON.stringify(data)
	if json_str.is_empty():
		return Result.err_ex(BaseStorageSystem.ERR_PARSE_ERROR, "Failed to serialize JSON for '%s'." % path, {"path": path}, false, null, FrameworkError.CATEGORY_VALIDATION)
	return _write_encoded_bytes(path, json_str.to_utf8_buffer(), enc_key, compressed, atomic)


static func _write_encoded_bytes(
	path: String,
	raw_bytes: PackedByteArray,
	enc_key: String,
	compressed: bool,
	atomic: bool
) -> Result:
	if not enc_key.is_empty():
		var payload := raw_bytes
		if compressed:
			var comp_res := ZstdCodec.compress_bytes(raw_bytes, FileAccess.COMPRESSION_ZSTD)
			if comp_res.is_err():
				return comp_res
			payload = comp_res.value as PackedByteArray
		return FileIO.write_encrypted(path, payload, enc_key, atomic)
	if compressed:
		return FileIO.write_compressed(path, raw_bytes, FileAccess.COMPRESSION_ZSTD, atomic)
	return FileIO.write_bytes(path, raw_bytes, atomic)


static func _read_decoded_bytes(
	path: String,
	enc_key: String,
	compressed: bool,
	allow_plaintext_fallback: bool
) -> Result:
	if not enc_key.is_empty():
		var dec_res := FileIO.read_encrypted(path, enc_key)
		if dec_res.is_err():
			var raw_file_res := FileIO.read_bytes(path)
			if raw_file_res.is_ok():
				var raw_file_bytes: PackedByteArray = raw_file_res.value as PackedByteArray
				if CryptoCipher.is_encrypted_envelope(raw_file_bytes):
					dec_res = CryptoCipher.decrypt_bytes(raw_file_bytes, enc_key)
				elif allow_plaintext_fallback and not _has_cipher_magic(raw_file_bytes):
					if ZstdCodec.is_compressed_frame(raw_file_bytes):
						return ZstdCodec.decompress_bytes(raw_file_bytes)
					return Result.ok(raw_file_bytes)
			if dec_res.is_err():
				return Result.err_ex(
					BaseStorageSystem.ERR_DECRYPT_FAILED,
					dec_res.error_message(),
					{"path": path},
					false,
					dec_res.error,
					FrameworkError.CATEGORY_VALIDATION
				)
		var decrypted_bytes: PackedByteArray = dec_res.value as PackedByteArray
		if ZstdCodec.is_compressed_frame(decrypted_bytes):
			return ZstdCodec.decompress_bytes(decrypted_bytes)
		return Result.ok(decrypted_bytes)

	if compressed:
		var comp_res := FileIO.read_compressed(path)
		if comp_res.is_ok():
			return comp_res
		var raw_res := FileIO.read_bytes(path)
		if raw_res.is_ok():
			var raw_bytes: PackedByteArray = raw_res.value as PackedByteArray
			if ZstdCodec.is_compressed_frame(raw_bytes):
				return ZstdCodec.decompress_bytes(raw_bytes)
			if allow_plaintext_fallback and not _has_cipher_magic(raw_bytes):
				return Result.ok(raw_bytes)
		return comp_res

	return FileIO.read_bytes(path)


static func _has_cipher_magic(bytes: PackedByteArray) -> bool:
	if bytes.size() < 4:
		return false
	var magic: String = bytes.slice(0, 4).get_string_from_ascii()
	return magic == CryptoCipher.CIPHER_MAGIC or magic == _GODOT_ENCRYPTED_MAGIC


static func _wrap_disk_error(res: Result, path: String) -> Result:
	var code := res.error_code()
	if code.begins_with("Storage."):
		return res
	if code == CryptoCipher.ERR_TAMPERED or code == CryptoCipher.ERR_DECRYPT_FAILED or code == CryptoDigest.ERR_SIGNATURE_MISMATCH:
		return Result.err_ex(BaseStorageSystem.ERR_DECRYPT_FAILED, res.error_message(), {"path": path}, false, res.error, FrameworkError.CATEGORY_VALIDATION)
	if code == FileIO.ERR_PARSE_ERROR:
		return Result.err_ex(BaseStorageSystem.ERR_PARSE_ERROR, res.error_message(), {"path": path}, false, res.error, FrameworkError.CATEGORY_VALIDATION)
	if code == FileIO.ERR_HASH_MISMATCH:
		return Result.err_ex(BaseStorageSystem.ERR_HASH_MISMATCH, res.error_message(), {"path": path}, false, res.error, FrameworkError.CATEGORY_VALIDATION)
	return Result.err_ex(BaseStorageSystem.ERR_IO_ERROR, res.error_message(), {"path": path}, res.is_retryable(), res.error, FrameworkError.CATEGORY_IO)
#endregion
