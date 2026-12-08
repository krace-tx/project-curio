class_name FileIO
extends RefCounted

## 事务级安全文件读写、压缩加密落盘、完整性哈希与文件条目委托门面。[br]
##
## 定位：归属 platform/io 外部通道层，为全框架与业务提供零 DirAccess 依赖的文件内容读写、原子落盘与文件生命周期统一入口。[br]
## 核心流程：校验路径边界 -> FileAccess 读写或 .tmp 事务落盘 -> 底层目录创建与条目移动删除全权委托 SandboxFS。[br]
## 依赖边界：单向依赖 SandboxFS、ZstdCodec、CryptoCipher、Result 与 FrameworkError，内部严禁调用 DirAccess。

#region Constants & Error Codes

## 流式分块读写缓冲区大小 64 KB
const CHUNK_SIZE: int = SandboxFS.CHUNK_SIZE
## 原子写入临时文件后缀
const TMP_SUFFIX: String = SandboxFS.TMP_SUFFIX
## 跨平台覆盖替换安全回滚后缀
const SWAP_SUFFIX: String = SandboxFS.SWAP_SUFFIX
## Godot 原生压缩容器 4 字节魔数头
const _GODOT_COMPRESSED_MAGIC: String = "GCPF"
## Godot 原生加密容器 4 字节魔数头
const _GODOT_ENCRYPTED_MAGIC: String = "GDEC"

## 路径为空错误码
const ERR_EMPTY_PATH: String = SandboxFS.ERR_EMPTY_PATH
## 路径非法错误码
const ERR_INVALID_PATH: String = SandboxFS.ERR_INVALID_PATH
## 只读卷拒绝写入错误码
const ERR_READ_ONLY: String = SandboxFS.ERR_READ_ONLY
## 目标不存在错误码
const ERR_NOT_FOUND: String = SandboxFS.ERR_NOT_FOUND
## 文件打开失败错误码
const ERR_OPEN_FAILED: String = SandboxFS.ERR_OPEN_FAILED
## 底层读写失败错误码
const ERR_IO_ERROR: String = SandboxFS.ERR_IO_ERROR
## JSON 序列化或解析失败错误码
const ERR_PARSE_ERROR: String = "File.ParseError"
## 文件摘要校验失配错误码
const ERR_HASH_MISMATCH: String = "File.HashMismatch"

#endregion


#region Public API - Text, Binary & JSON Read/Write

## 将 UTF-8 文本写入目标路径，可选启用 .tmp 事务原子替换。[br]
## [param filepath] 目标文件路径。[br]
## [param content] 待写入文本。[br]
## [param atomic] 是否启用原子落盘。
static func write_text(filepath: String, content: String, atomic: bool = false) -> Result:
	return write_bytes(filepath, content.to_utf8_buffer(), atomic)


## 从目标路径读取 UTF-8 文本内容。[br]
## [param filepath] 源文件路径。
static func read_text(filepath: String) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var file: FileAccess = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Read failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var content: String = file.get_as_text()
	var io_err: Error = file.get_error()
	file.close()

	if io_err != OK and io_err != ERR_FILE_EOF:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Read failed: I/O error while reading '%s'." % filepath, io_err, {"path": filepath})

	return Result.ok(content)


## 在文件末尾追加 UTF-8 文本，文件不存在时自动创建。[br]
## [param filepath] 目标文件路径。[br]
## [param content] 追加文本。
static func append_text(filepath: String, content: String) -> Result:
	return append_bytes(filepath, content.to_utf8_buffer())


## 将二进制字节流写入目标路径，可选启用 .tmp 事务原子落盘。[br]
## [param filepath] 目标文件路径。[br]
## [param bytes] 待写入字节流。[br]
## [param atomic] 是否启用原子替换。
static func write_bytes(filepath: String, bytes: PackedByteArray, atomic: bool = false) -> Result:
	var guard: Result = SandboxFS.validate_write_path(filepath)
	if guard.is_err():
		return guard

	if not atomic:
		return _write_bytes_direct(filepath, bytes)

	var tmp_path: String = filepath + TMP_SUFFIX
	var write_res: Result = _write_bytes_direct(tmp_path, bytes)
	if write_res.is_err():
		remove_file(tmp_path)
		return write_res

	var rename_res: Result = rename_file(tmp_path, filepath)
	if rename_res.is_err():
		remove_file(tmp_path)
		return rename_res

	return Result.ok()


## 从目标路径读取全部二进制字节流并校验读取完整性。[br]
## [param filepath] 源文件路径。
static func read_bytes(filepath: String) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var file: FileAccess = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Read failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var length: int = file.get_length()
	if length <= 0:
		file.close()
		return Result.ok(PackedByteArray())

	var buffer: PackedByteArray = file.get_buffer(length)
	var io_err: Error = file.get_error()
	file.close()

	if (io_err != OK and io_err != ERR_FILE_EOF) or buffer.size() != length:
		return SandboxFS.err_from_godot(
			ERR_IO_ERROR,
			"Read failed: incomplete buffer read for '%s' %d of %d bytes." % [filepath, buffer.size(), length],
			io_err if io_err != OK else ERR_FILE_CORRUPT,
			{"path": filepath, "expected_bytes": length, "actual_bytes": buffer.size()}
		)

	return Result.ok(buffer)


## 在文件末尾追加二进制字节流，目标不存在时自动创建。[br]
## [param filepath] 目标文件路径。[br]
## [param bytes] 追加字节流。
static func append_bytes(filepath: String, bytes: PackedByteArray) -> Result:
	var guard: Result = SandboxFS.validate_write_path(filepath)
	if guard.is_err():
		return guard

	if not FileAccess.file_exists(filepath):
		return _write_bytes_direct(filepath, bytes)

	if bytes.is_empty():
		return Result.ok()

	var file: FileAccess = FileAccess.open(filepath, FileAccess.READ_WRITE)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Append failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	file.seek_end()
	var stored: bool = file.store_buffer(bytes)
	file.flush()
	var io_err: Error = file.get_error()
	file.close()

	if not stored or io_err != OK:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Append failed: disk write error on '%s'." % filepath, io_err, {"path": filepath})

	return Result.ok()


## 将 [Dictionary] 或 [Array] 序列化为 JSON 并写入文件。[br]
## [param filepath] 目标文件路径。[br]
## [param data] 待序列化容器。[br]
## [param indent] 是否输出制表符缩进美化格式。[br]
## [param atomic] 是否启用原子落盘。
static func write_json(filepath: String, data: Variant, indent: bool = false, atomic: bool = false) -> Result:
	if not (data is Dictionary or data is Array):
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"Write JSON failed: root data must be Dictionary or Array.",
			{"path": filepath, "actual_type": type_string(typeof(data))},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var json_string: String = JSON.stringify(data, "\t" if indent else "", false)
	if json_string.is_empty():
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"Write JSON failed: JSON.stringify returned empty string.",
			{"path": filepath},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	return write_text(filepath, json_string, atomic)


## 从文件读取文本并反序列化为 [Dictionary] 或 [Array]。[br]
## [param filepath] 源文件路径。
static func read_json(filepath: String) -> Result:
	var text_res: Result = read_text(filepath)
	if text_res.is_err():
		return text_res
	return _parse_json_container(filepath, str(text_res.value), "Read JSON failed")

#endregion


#region Public API - Compressed & Encrypted I/O

## 将二进制数据压缩后写入文件，默认使用 ZSTD 算法。[br]
## [param filepath] 目标文件路径。[br]
## [param bytes] 待压缩原始字节流。[br]
## [param compression_mode] 压缩算法枚举。[br]
## [param atomic] 是否启用原子替换。
static func write_compressed(
	filepath: String,
	bytes: PackedByteArray,
	compression_mode: FileAccess.CompressionMode = FileAccess.COMPRESSION_ZSTD,
	atomic: bool = false
) -> Result:
	var guard: Result = SandboxFS.validate_write_path(filepath)
	if guard.is_err():
		return guard

	var target_path: String = (filepath + TMP_SUFFIX) if atomic else filepath
	var dir_res: Result = SandboxFS.ensure_dir_exists(target_path.get_base_dir())
	if dir_res.is_err():
		return dir_res

	var file: FileAccess = FileAccess.open_compressed(target_path, FileAccess.WRITE, compression_mode)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Write compressed failed: cannot open '%s'." % target_path, FileAccess.get_open_error(), {"path": filepath})

	var stored: bool = file.store_buffer(bytes)
	file.flush()
	var io_err: Error = file.get_error()
	file.close()

	if not stored or io_err != OK:
		if atomic:
			remove_file(target_path)
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Write compressed failed: I/O error on '%s'." % target_path, io_err, {"path": filepath})

	if atomic:
		var rename_res: Result = rename_file(target_path, filepath)
		if rename_res.is_err():
			remove_file(target_path)
			return rename_res

	return Result.ok()


## 从压缩文件读取并解压还原字节流，自动兼容 FWKZ 内存帧与 Godot GCPF 容器。[br]
## [param filepath] 源文件路径。[br]
## [param compression_mode] Godot GCPF 容器使用的压缩算法。
static func read_compressed(
	filepath: String,
	compression_mode: FileAccess.CompressionMode = FileAccess.COMPRESSION_ZSTD
) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var magic: String = _peek_file_magic(filepath)
	if magic == ZstdCodec.MAGIC:
		var raw_res: Result = read_bytes(filepath)
		if raw_res.is_err():
			return raw_res
		return ZstdCodec.decompress_bytes(raw_res.value as PackedByteArray)

	if magic != _GODOT_COMPRESSED_MAGIC:
		return Result.err_ex(
			ERR_IO_ERROR,
			"Read compressed failed: unrecognized compression header in '%s'." % filepath,
			{"path": filepath, "magic": magic},
			false,
			ERR_FILE_UNRECOGNIZED,
			FrameworkError.CATEGORY_VALIDATION
		)

	var file: FileAccess = FileAccess.open_compressed(filepath, FileAccess.READ, compression_mode)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Read compressed failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var length: int = file.get_length()
	var buffer: PackedByteArray = file.get_buffer(length) if length > 0 else PackedByteArray()
	var io_err: Error = file.get_error()
	file.close()

	if io_err != OK and io_err != ERR_FILE_EOF:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Read compressed failed: corrupted stream in '%s'." % filepath, io_err, {"path": filepath})

	return Result.ok(buffer)


## 使用 FWKE 认证加密信封将字节流加密写入文件。[br]
## [param filepath] 目标文件路径。[br]
## [param bytes] 明文字节流。[br]
## [param password] 非空加密口令。[br]
## [param atomic] 是否启用原子落盘。
static func write_encrypted(filepath: String, bytes: PackedByteArray, password: String, atomic: bool = false) -> Result:
	var guard: Result = SandboxFS.validate_write_path(filepath)
	if guard.is_err():
		return guard
	if password.is_empty():
		return Result.err_ex(ERR_INVALID_PATH, "Write encrypted failed: password cannot be empty.", {"path": filepath}, false, null, FrameworkError.CATEGORY_PARAM)

	var enc_res: Result = CryptoCipher.encrypt_bytes(bytes, password)
	if enc_res.is_err():
		return enc_res

	return write_bytes(filepath, enc_res.value as PackedByteArray, atomic)


## 从加密文件读取并解密还原字节流，自动兼容 FWKE 信封与 Godot GDEC 容器。[br]
## [param filepath] 源文件路径。[br]
## [param password] 非空解密口令。
static func read_encrypted(filepath: String, password: String) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard
	if password.is_empty():
		return Result.err_ex(ERR_INVALID_PATH, "Read encrypted failed: password cannot be empty.", {"path": filepath}, false, null, FrameworkError.CATEGORY_PARAM)

	var magic: String = _peek_file_magic(filepath)
	if magic == CryptoCipher.CIPHER_MAGIC:
		var raw_res: Result = read_bytes(filepath)
		if raw_res.is_err():
			return raw_res
		return CryptoCipher.decrypt_bytes(raw_res.value as PackedByteArray, password)

	if magic != _GODOT_ENCRYPTED_MAGIC:
		return Result.err_ex(
			ERR_OPEN_FAILED,
			"Read encrypted failed: unrecognized cipher header in '%s'." % filepath,
			{"path": filepath, "magic": magic},
			false,
			ERR_FILE_UNRECOGNIZED,
			FrameworkError.CATEGORY_VALIDATION
		)

	var file: FileAccess = FileAccess.open_encrypted_with_pass(filepath, FileAccess.READ, password)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Read encrypted failed: cannot open or wrong password for '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var length: int = file.get_length()
	var buffer: PackedByteArray = file.get_buffer(length) if length > 0 else PackedByteArray()
	var io_err: Error = file.get_error()
	file.close()

	if io_err != OK and io_err != ERR_FILE_EOF:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Read encrypted failed: corrupted cipher stream in '%s'." % filepath, io_err, {"path": filepath})

	return Result.ok(buffer)


## 将容器序列化为 JSON，可选先经 ZstdCodec 压缩后以 FWKE 加密落盘。[br]
## [param filepath] 目标文件路径。[br]
## [param data] 待序列化容器。[br]
## [param password] 非空加密口令。[br]
## [param compress] 加密前是否执行 ZSTD 帧压缩。[br]
## [param atomic] 是否启用原子落盘。
static func write_encrypted_json(
	filepath: String,
	data: Variant,
	password: String,
	compress: bool = true,
	atomic: bool = true
) -> Result:
	if not (data is Dictionary or data is Array):
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"Write encrypted JSON failed: root data must be Dictionary or Array.",
			{"path": filepath, "actual_type": type_string(typeof(data))},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var json_str: String = JSON.stringify(data)
	if json_str.is_empty():
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"Write encrypted JSON failed: JSON.stringify returned empty string.",
			{"path": filepath},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	var payload_bytes: PackedByteArray = json_str.to_utf8_buffer()
	if compress:
		var comp_res: Result = ZstdCodec.compress_bytes(payload_bytes)
		if comp_res.is_err():
			return comp_res
		payload_bytes = comp_res.value as PackedByteArray

	return write_encrypted(filepath, payload_bytes, password, atomic)


## 从加密文件解密并按需解压 FWKZ 帧，最终反序列化为容器。[br]
## [param filepath] 源文件路径。[br]
## [param password] 非空解密口令。
static func read_encrypted_json(filepath: String, password: String) -> Result:
	var dec_res: Result = read_encrypted(filepath, password)
	if dec_res.is_err():
		return dec_res

	var raw_bytes: PackedByteArray = dec_res.value as PackedByteArray
	if ZstdCodec.is_compressed_frame(raw_bytes):
		var decomp_res: Result = ZstdCodec.decompress_bytes(raw_bytes)
		if decomp_res.is_err():
			return decomp_res
		raw_bytes = decomp_res.value as PackedByteArray

	return _parse_json_container(filepath, raw_bytes.get_string_from_utf8(), "Read encrypted JSON failed")

#endregion


#region Public API - File Lifecycle Delegation & Hashing

## 安全删除指定文件，底层委托 [method SandboxFS.remove_entry]。[br]
## [param filepath] 待删除文件路径。
static func remove_file(filepath: String) -> Result:
	return SandboxFS.remove_entry(filepath)


## 复制文件并支持跨卷流式降级，底层委托 [method SandboxFS.copy_entry]。[br]
## [param src_path] 源文件路径。[br]
## [param dst_path] 目标文件路径。
static func copy_file(src_path: String, dst_path: String) -> Result:
	return SandboxFS.copy_entry(src_path, dst_path)


## 安全重命名或移动文件并支持跨平台回滚保护，底层委托 [method SandboxFS.rename_entry]。[br]
## [param src_path] 源文件路径。[br]
## [param dst_path] 目标文件路径。
static func rename_file(src_path: String, dst_path: String) -> Result:
	return SandboxFS.rename_entry(src_path, dst_path)


## 计算指定文件的 32 位小写十六进制 MD5 摘要。[br]
## [param filepath] 目标文件路径。
static func md5(filepath: String) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var digest: String = FileAccess.get_md5(filepath).strip_edges().to_lower()
	if digest.is_empty():
		return Result.err_ex(ERR_IO_ERROR, "MD5 calculation failed for '%s'." % filepath, {"path": filepath}, false, null, FrameworkError.CATEGORY_IO)
	return Result.ok(digest)


## 计算指定文件的 64 位小写十六进制 SHA-256 摘要。[br]
## [param filepath] 目标文件路径。
static func sha256(filepath: String) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var digest: String = FileAccess.get_sha256(filepath).strip_edges().to_lower()
	if digest.is_empty():
		return Result.err_ex(ERR_IO_ERROR, "SHA-256 calculation failed for '%s'." % filepath, {"path": filepath}, false, null, FrameworkError.CATEGORY_IO)
	return Result.ok(digest)


## 校验文件 MD5 摘要是否与预期值匹配。[br]
## [param filepath] 目标文件路径。[br]
## [param expected_md5] 预期 MD5 字符串。
static func verify_md5(filepath: String, expected_md5: String) -> Result:
	var expected_norm: String = expected_md5.strip_edges().to_lower()
	if expected_norm.is_empty():
		return Result.err_ex(ERR_INVALID_PATH, "Verify MD5 failed: expected_md5 is empty.", {"path": filepath}, false, null, FrameworkError.CATEGORY_PARAM)

	var md5_res: Result = md5(filepath)
	if md5_res.is_err():
		return md5_res

	var actual_md5: String = str(md5_res.value)
	if actual_md5 != expected_norm:
		return Result.err_ex(
			ERR_HASH_MISMATCH,
			"MD5 mismatch for '%s' expected %s got %s." % [filepath, expected_norm, actual_md5],
			{"path": filepath, "expected": expected_norm, "actual": actual_md5},
			true,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(actual_md5)


## 流式预读文件头部指定字节数以预热操作系统文件页缓存。[br]
## [param filepath] 目标文件路径。[br]
## [param max_bytes] 最大预读字节数，默认 512 KB。
static func warm_file_head(filepath: String, max_bytes: int = 524288) -> Result:
	var guard: Result = SandboxFS.validate_read_path(filepath)
	if guard.is_err():
		return guard

	var file: FileAccess = FileAccess.open(filepath, FileAccess.READ)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Warm file head failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var target_bytes: int = mini(int(file.get_length()), maxi(0, max_bytes))
	var remaining: int = target_bytes
	var read_total: int = 0

	while remaining > 0:
		var step: int = mini(remaining, CHUNK_SIZE)
		var chunk: PackedByteArray = file.get_buffer(step)
		if chunk.is_empty():
			break
		read_total += chunk.size()
		remaining -= chunk.size()
		if chunk.size() < step:
			break

	var io_err: Error = file.get_error()
	file.close()

	if io_err != OK and io_err != ERR_FILE_EOF:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Warm file head failed: I/O error while reading '%s'." % filepath, io_err, {"path": filepath})

	return Result.ok(read_total)


## 判断指定路径文件是否存在，委托 [method SandboxFS.file_exists]。
static func file_exists(filepath: String) -> bool:
	return SandboxFS.file_exists(filepath)


## 判断文件或已编译资源是否存在，委托 [method SandboxFS.resource_or_file_exists]。
static func resource_or_file_exists(filepath: String) -> bool:
	return SandboxFS.resource_or_file_exists(filepath)


## 获取文件字节大小，委托 [method SandboxFS.get_file_size]。
static func get_file_size(filepath: String) -> int:
	return SandboxFS.get_file_size(filepath)


## 获取文件修改时间戳，委托 [method SandboxFS.get_modified_time]。
static func get_modified_time(filepath: String) -> int:
	return SandboxFS.get_modified_time(filepath)

#endregion


#region Internal Helpers

## 嗅探文件前 4 字节 ASCII 魔数头以区分加密或压缩格式。
static func _peek_file_magic(filepath: String) -> String:
	var f: FileAccess = FileAccess.open(filepath, FileAccess.READ)
	if f == null:
		return ""
	if f.get_length() < 4:
		f.close()
		return ""
	var header: PackedByteArray = f.get_buffer(4)
	f.close()
	return header.get_string_from_ascii()


## 直接写入字节流并自动通过 SandboxFS 创建缺失父目录。
static func _write_bytes_direct(filepath: String, bytes: PackedByteArray) -> Result:
	var dir_res: Result = SandboxFS.ensure_dir_exists(filepath.get_base_dir())
	if dir_res.is_err():
		return dir_res

	var file: FileAccess = FileAccess.open(filepath, FileAccess.WRITE)
	if file == null:
		return SandboxFS.err_from_godot(ERR_OPEN_FAILED, "Write failed: cannot open '%s'." % filepath, FileAccess.get_open_error(), {"path": filepath})

	var stored: bool = true
	if not bytes.is_empty():
		stored = file.store_buffer(bytes)
	file.flush()
	var io_err: Error = file.get_error()
	file.close()

	if not stored or io_err != OK:
		return SandboxFS.err_from_godot(ERR_IO_ERROR, "Write failed: I/O error while writing '%s'." % filepath, io_err if io_err != OK else ERR_FILE_CANT_WRITE, {"path": filepath, "bytes": bytes.size()})

	return Result.ok()


## 解析 JSON 文本并校验根节点为 Dictionary 或 Array。
static func _parse_json_container(filepath: String, raw_text: String, prefix: String) -> Result:
	if raw_text.strip_edges().is_empty():
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"%s: file '%s' is empty or whitespace only." % [prefix, filepath],
			{"path": filepath},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	var json: JSON = JSON.new()
	var err: Error = json.parse(raw_text)
	if err != OK:
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"%s: parse error in '%s' line %d: %s." % [prefix, filepath, json.get_error_line(), json.get_error_message()],
			{"path": filepath, "line": json.get_error_line(), "reason": json.get_error_message()},
			false,
			err,
			FrameworkError.CATEGORY_VALIDATION
		)

	var data: Variant = json.data
	if not (data is Dictionary or data is Array):
		return Result.err_ex(
			ERR_PARSE_ERROR,
			"%s: root is not Dictionary or Array in '%s'." % [prefix, filepath],
			{"path": filepath, "root_type": type_string(typeof(data))},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(data)

#endregion
