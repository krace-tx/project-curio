class_name ZstdCodec
extends RefCounted

## 带精确原始长度头的内存二进制帧压缩编解码器。[br]
##
## 定位：归属 core/codec 编解码内核，与 ResourceCodec、VariantCodec、ImageCodec 并列负责原始字节流帧压缩。[br]
## 核心流程：compress_bytes 写入 FWKZ 帧头与原始长度后执行 ZSTD 压缩 -> decompress_bytes 校验魔数与防炸弹上限后按精确长度解压。[br]
## 依赖边界：仅依赖 Result 与 FrameworkError，零文件系统与上层服务依赖。

#region Constants & Error Codes

## 内存压缩帧 4 字节二进制魔数头
const MAGIC: String = "FWKZ"
## 压缩帧头固定长度，由 4 字节魔数、1 字节模式与 8 字节原始长度组成
const _HEADER_SIZE: int = 13
## 单次内存解压安全上限 256 MB，防御 Zip Bomb 内存耗尽攻击
const _MAX_DECOMPRESS_BYTES: int = 256 * 1024 * 1024

## 压缩操作失败错误码
const ERR_COMPRESS_FAILED: String = "Zstd.CompressFailed"
## 解压或帧头校验失败错误码
const ERR_DECOMPRESS_FAILED: String = "Zstd.DecompressFailed"

#endregion


#region Public API

## 将原始字节流压缩并封装为携带精确原始长度头的 FWKZ 压缩帧。[br]
## [param raw_bytes] 待压缩原始字节流，允许空数组。[br]
## [param compression_mode] Godot 引擎压缩算法枚举，默认 ZSTD。[br]
## 返回 [Result]，成功时值为压缩后的 [PackedByteArray]。
static func compress_bytes(
	raw_bytes: PackedByteArray,
	compression_mode: FileAccess.CompressionMode = FileAccess.COMPRESSION_ZSTD
) -> Result:
	var orig_size: int = raw_bytes.size()
	var comp_body: PackedByteArray = PackedByteArray()
	if orig_size > 0:
		comp_body = raw_bytes.compress(compression_mode)
		if comp_body.is_empty():
			return Result.err_ex(
				ERR_COMPRESS_FAILED,
				"Memory compress failed: PackedByteArray.compress returned empty for %d bytes." % orig_size,
				{"original_size": orig_size, "mode": compression_mode},
				false,
				null,
				FrameworkError.CATEGORY_IO
			)

	var header: PackedByteArray = PackedByteArray()
	header.resize(_HEADER_SIZE)
	var magic_bytes: PackedByteArray = MAGIC.to_ascii_buffer()
	for i in 4:
		header[i] = magic_bytes[i]
	header.encode_u8(4, int(compression_mode) & 0xFF)
	header.encode_s64(5, orig_size)
	header.append_array(comp_body)
	return Result.ok(header)


## 从 FWKZ 压缩帧中按头内原始长度 O(1) 精确预分配并解压还原字节流。[br]
## [param framed_bytes] 由 [method compress_bytes] 生成的压缩帧。[br]
## 返回 [Result]，成功时值为解压后的 [PackedByteArray]。
static func decompress_bytes(framed_bytes: PackedByteArray) -> Result:
	if not is_compressed_frame(framed_bytes):
		return Result.err_ex(
			ERR_DECOMPRESS_FAILED,
			"Memory decompress failed: missing FWKZ frame header.",
			{"size": framed_bytes.size()},
			false,
			ERR_FILE_UNRECOGNIZED,
			FrameworkError.CATEGORY_VALIDATION
		)

	var mode: FileAccess.CompressionMode = framed_bytes.decode_u8(4) as FileAccess.CompressionMode
	var orig_size: int = framed_bytes.decode_s64(5)
	if orig_size < 0 or orig_size > _MAX_DECOMPRESS_BYTES:
		return Result.err_ex(
			ERR_DECOMPRESS_FAILED,
			"Memory decompress failed: invalid uncompressed size %d." % orig_size,
			{"original_size": orig_size},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	if orig_size == 0:
		return Result.ok(PackedByteArray())

	var comp_body: PackedByteArray = framed_bytes.slice(_HEADER_SIZE, framed_bytes.size())
	if comp_body.is_empty():
		return Result.err_ex(
			ERR_DECOMPRESS_FAILED,
			"Memory decompress failed: empty compressed payload for %d bytes." % orig_size,
			{"original_size": orig_size},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	var decompressed: PackedByteArray = comp_body.decompress(orig_size, mode)
	if decompressed.size() != orig_size:
		return Result.err_ex(
			ERR_DECOMPRESS_FAILED,
			"Memory decompress failed: corrupted stream got %d of %d bytes." % [decompressed.size(), orig_size],
			{"expected_size": orig_size, "actual_size": decompressed.size()},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(decompressed)


## 判断字节流是否携带 FWKZ 内存压缩帧头。[br]
## [param bytes] 待嗅探的字节数组。[br]
## 返回布尔值表示是否匹配帧魔数与最小长度。
static func is_compressed_frame(bytes: PackedByteArray) -> bool:
	if bytes.size() < _HEADER_SIZE:
		return false
	return bytes.slice(0, 4).get_string_from_ascii() == MAGIC

#endregion
