class_name Uuid
extends RefCounted

## RFC 4122 随机唯一标识符生成与格式校验原语。
##
## 定位：归属 framework/core/crypto，提供纯无状态的加密随机 UUID v4 生成与标准 36 字符格式核验。
## 核心流程：通过引擎 Crypto 生成 16 字节随机熵 -> 写入 v4 版本位与变体位 -> 格式化为 8-4-4-4-12 十六进制文本。
## 依赖边界：零外部模块依赖，仅使用引擎原生 Crypto。

#region Constants
## 标准 UUID 二进制字节长度。
const _UUID_BYTE_COUNT: int = 16
## 标准带连字符 UUID 字符串总长度。
const _UUID_TEXT_LENGTH: int = 36
## 版本位所在字节下标。
const _VERSION_BYTE_INDEX: int = 6
## 变体位所在字节下标。
const _VARIANT_BYTE_INDEX: int = 8
## 标准 UUID 文本分段长度表。
const _SEGMENT_LENGTHS: Array[int] = [8, 4, 4, 4, 12]
#endregion

#region Public API
## 生成随机 UUID v4 并返回小写带连字符的 36 字符标准字符串。
static func v4() -> String:
	var crypto := Crypto.new()
	var bytes := crypto.generate_random_bytes(_UUID_BYTE_COUNT)
	bytes[_VERSION_BYTE_INDEX] = (bytes[_VERSION_BYTE_INDEX] & 0x0F) | 0x40
	bytes[_VARIANT_BYTE_INDEX] = (bytes[_VARIANT_BYTE_INDEX] & 0x3F) | 0x80
	var hex := bytes.hex_encode()
	var segments := PackedStringArray()
	var cursor := 0
	for length: int in _SEGMENT_LENGTHS:
		segments.append(hex.substr(cursor, length))
		cursor += length
	return "-".join(segments)


## 校验输入字符串是否为合法的标准 8-4-4-4-12 十六进制 UUID 格式。
static func is_valid(uuid: String) -> bool:
	if uuid.length() != _UUID_TEXT_LENGTH:
		return false
	var parts := uuid.split("-", false)
	if parts.size() != _SEGMENT_LENGTHS.size():
		return false
	for i: int in range(_SEGMENT_LENGTHS.size()):
		if parts[i].length() != _SEGMENT_LENGTHS[i] or not parts[i].is_valid_hex_number(false):
			return false
	return true
#endregion
