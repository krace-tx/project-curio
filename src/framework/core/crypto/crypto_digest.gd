class_name CryptoDigest
extends RefCounted

## 无状态密码学摘要、HMAC 签名、密钥派生与安全随机原语。[br]
##
## 定位：归属 core/crypto 密码学原语层，专职处理哈希、RFC 2104 HMAC-SHA256、常量时间比对、CSPRNG、设备绑定 KDF 与 HTTP 签名。[br]
## 核心流程：输入统一转字节 -> HashingContext 或 Crypto 计算摘要与签名 -> 恒定时间比对防时序侧信道攻击。[br]
## 依赖边界：仅依赖 Result、FrameworkError 与引擎 Crypto/HashingContext，零磁盘 I/O 与上层依赖。

#region Constants & Error Codes

## HMAC-SHA256 输出摘要固定字节长度
const HMAC_SHA256_SIZE: int = 32
## 密钥派生默认领域盐前缀
const _KDF_DEFAULT_SALT: String = "framework_kdf_v1"
## RFC 2104 SHA-256 块长度字节数
const _HMAC_BLOCK_SIZE: int = 64

## 密钥或口令为空错误码
const ERR_EMPTY_KEY: String = "Crypto.EmptyKey"
## 参数非法错误码
const ERR_INVALID_PARAM: String = "Crypto.InvalidParam"
## HMAC 签名校验不匹配错误码
const ERR_SIGNATURE_MISMATCH: String = "Crypto.SignatureMismatch"

#endregion


#region Public API - Hashing, HMAC & Random

## 计算二进制或文本数据的 16 字节原始 MD5 摘要。[br]
## [param data] 待摘要的 [PackedByteArray] 或 [String]。
static func md5_bytes(data: Variant) -> PackedByteArray:
	var raw: PackedByteArray = _to_bytes(data)
	if raw.is_empty():
		return "".md5_buffer()
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(raw)
	return ctx.finish()


## 计算二进制或文本数据的 32 位小写十六进制 MD5 摘要。[br]
## [param data] 待摘要的数据。
static func md5_hex(data: Variant) -> String:
	return md5_bytes(data).hex_encode()


## 计算二进制或文本数据的 32 字节原始 SHA-256 摘要。[br]
## [param data] 待摘要的 [PackedByteArray] 或 [String]。
static func sha256_bytes(data: Variant) -> PackedByteArray:
	var raw: PackedByteArray = _to_bytes(data)
	if raw.is_empty():
		return "".sha256_buffer()
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(raw)
	return ctx.finish()


## 计算二进制或文本数据的 64 位小写十六进制 SHA-256 摘要。[br]
## [param data] 待摘要的数据。
static func sha256_hex(data: Variant) -> String:
	return sha256_bytes(data).hex_encode()


## 计算基于 SHA-256 的 HMAC 消息认证码并返回 32 字节结果。[br]
## [param key] 非空签名密钥，支持 [String] 或 [PackedByteArray]。[br]
## [param data] 待签名负载，允许空负载。
static func hmac_sha256(key: Variant, data: Variant) -> Result:
	var key_bytes: PackedByteArray = _to_bytes(key)
	if key_bytes.is_empty():
		return Result.err_ex(
			ERR_EMPTY_KEY,
			"HMAC-SHA256 failed: key cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var digest: PackedByteArray = hmac_sha256_raw(key_bytes, _to_bytes(data))
	if digest.size() != HMAC_SHA256_SIZE:
		return Result.err_ex(
			ERR_INVALID_PARAM,
			"HMAC-SHA256 failed: unexpected digest length %d." % digest.size(),
			{},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)
	return Result.ok(digest)


## 计算基于 SHA-256 的 64 位小写十六进制 HMAC 签名字符串。[br]
## [param key] 非空签名密钥。[br]
## [param data] 待签名负载。
static func hmac_sha256_hex(key: Variant, data: Variant) -> Result:
	var res: Result = hmac_sha256(key, data)
	if res.is_err():
		return res
	var digest: PackedByteArray = res.value as PackedByteArray
	return Result.ok(digest.hex_encode())


## 以恒定时间校验数据的 HMAC-SHA256 十六进制签名是否匹配。[br]
## [param key] 签名密钥。[br]
## [param data] 待校验负载。[br]
## [param expected_hex] 预期 64 位十六进制签名。
static func verify_hmac_sha256(key: Variant, data: Variant, expected_hex: String) -> Result:
	var clean_expected: String = expected_hex.strip_edges().to_lower()
	if clean_expected.length() != HMAC_SHA256_SIZE * 2 or not clean_expected.is_valid_hex_number(false):
		return Result.err_ex(
			ERR_SIGNATURE_MISMATCH,
			"HMAC verification failed: expected signature is not a valid 64-char hex string.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	var mac_res: Result = hmac_sha256(key, data)
	if mac_res.is_err():
		return mac_res

	var actual_bytes: PackedByteArray = mac_res.value as PackedByteArray
	var expected_bytes: PackedByteArray = clean_expected.hex_decode()
	if not constant_time_compare(actual_bytes, expected_bytes):
		return Result.err_ex(
			ERR_SIGNATURE_MISMATCH,
			"HMAC signature mismatch: data may have been tampered with.",
			{},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(true)


## 执行恒定时间字节数组相等性比对，防御时序侧信道分析。[br]
## [param trusted] 本地计算的可信字节流。[br]
## [param received] 外部输入的待校验字节流。
static func constant_time_compare(trusted: PackedByteArray, received: PackedByteArray) -> bool:
	if trusted.size() != received.size():
		return false
	if trusted.is_empty():
		return true
	var crypto: Crypto = Crypto.new()
	return crypto.constant_time_compare(trusted, received)


## 生成指定字节数的密码学安全随机字节流。[br]
## [param byte_count] 请求字节数，非正数返回空数组。
static func random_bytes(byte_count: int = 16) -> PackedByteArray:
	if byte_count <= 0:
		return PackedByteArray()
	var crypto: Crypto = Crypto.new()
	return crypto.generate_random_bytes(byte_count)


## 生成指定随机字节数对应的十六进制随机字符串。[br]
## [param byte_count] 原始随机字节数，输出字符数为两倍长度。
static func random_hex(byte_count: int = 16) -> String:
	return random_bytes(byte_count).hex_encode()


## 计算兼容空负载的标准 RFC 2104 原始 32 字节 HMAC-SHA256 摘要。[br]
## [param key_bytes] 原始密钥字节。[br]
## [param msg_bytes] 原始消息字节，允许为空。
static func hmac_sha256_raw(key_bytes: PackedByteArray, msg_bytes: PackedByteArray) -> PackedByteArray:
	if not key_bytes.is_empty() and not msg_bytes.is_empty():
		var crypto: Crypto = Crypto.new()
		var fast_mac: PackedByteArray = crypto.hmac_digest(HashingContext.HASH_SHA256, key_bytes, msg_bytes)
		if fast_mac.size() == HMAC_SHA256_SIZE:
			return fast_mac

	var norm_key: PackedByteArray = sha256_bytes(key_bytes) if key_bytes.size() > _HMAC_BLOCK_SIZE else key_bytes
	var o_key_pad: PackedByteArray = PackedByteArray()
	var i_key_pad: PackedByteArray = PackedByteArray()
	o_key_pad.resize(_HMAC_BLOCK_SIZE)
	i_key_pad.resize(_HMAC_BLOCK_SIZE)

	for i in _HMAC_BLOCK_SIZE:
		var k_byte: int = norm_key[i] if i < norm_key.size() else 0
		o_key_pad[i] = k_byte ^ 0x5C
		i_key_pad[i] = k_byte ^ 0x36

	i_key_pad.append_array(msg_bytes)
	o_key_pad.append_array(sha256_bytes(i_key_pad))
	return sha256_bytes(o_key_pad)

#endregion


#region Public API - Key Derivation & HTTP Request Signing

## 从口令与盐值双轮 HMAC 派生标准 32 字节密钥。[br]
## [param passphrase] 非空主口令。[br]
## [param salt] 可选领域盐值。[br]
## [param bind_device] 为 true 时混入设备硬件唯一指纹防止跨设备替档。
static func derive_key_bytes(
	passphrase: String,
	salt: String = "",
	bind_device: bool = false
) -> Result:
	var clean_pass: String = passphrase.strip_edges()
	if clean_pass.is_empty():
		return Result.err_ex(
			ERR_EMPTY_KEY,
			"Key derivation failed: passphrase cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var effective_salt: String = _KDF_DEFAULT_SALT + ":" + salt.strip_edges()
	if bind_device:
		var device_id: String = OS.get_unique_id().strip_edges()
		effective_salt += ":dev=" + (device_id if not device_id.is_empty() else OS.get_name())

	var round1: PackedByteArray = hmac_sha256_raw(effective_salt.to_utf8_buffer(), clean_pass.to_utf8_buffer())
	var round2: PackedByteArray = hmac_sha256_raw(round1, (clean_pass + ":" + effective_salt).to_utf8_buffer())
	return Result.ok(round2)


## 派生 64 位小写十六进制密钥口令字符串，空口令返回空串。[br]
## [param passphrase] 主口令。[br]
## [param salt] 可选领域盐值。[br]
## [param bind_device] 是否绑定当前设备硬件标识。
static func derive_passphrase(
	passphrase: String,
	salt: String = "",
	bind_device: bool = false
) -> String:
	var res: Result = derive_key_bytes(passphrase, salt, bind_device)
	if res.is_err():
		return ""
	var key_bytes: PackedByteArray = res.value as PackedByteArray
	return key_bytes.hex_encode()


## 按用途域隔离派生 32 字节子密钥，供加密与认证密钥分离使用。[br]
## [param passphrase] 主口令。[br]
## [param purpose] 子密钥用途标识。
static func derive_subkey(passphrase: String, purpose: String) -> PackedByteArray:
	return hmac_sha256_raw(
		("framework_subkey:" + purpose).to_utf8_buffer(),
		passphrase.to_utf8_buffer()
	)


## 为 HTTP 请求生成防篡改防重放的规范化 HMAC-SHA256 签名。[br]
## [param secret] 非空签名密钥。[br]
## [param method] HTTP 方法名。[br]
## [param path_or_url] 请求路径或完整 URL。[br]
## [param body_payload] 请求体文本或字节流。[br]
## [param timestamp_ms] 可选毫秒时间戳，负值时自动取当前系统时间。[br]
## [param nonce] 可选随机防重放串，为空时自动生成。
static func sign_http_request(
	secret: String,
	method: String,
	path_or_url: String,
	body_payload: Variant = "",
	timestamp_ms: int = -1,
	nonce: String = ""
) -> Result:
	var clean_secret: String = secret.strip_edges()
	if clean_secret.is_empty():
		return Result.err_ex(
			ERR_EMPTY_KEY,
			"HTTP request signing failed: secret cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var ts: int = timestamp_ms if timestamp_ms >= 0 else int(Time.get_unix_time_from_system() * 1000.0)
	var final_nonce: String = nonce.strip_edges() if not nonce.strip_edges().is_empty() else random_hex(12)
	var body_hash: String = sha256_hex(body_payload)
	var canonical: String = "%s\n%s\n%d\n%s\n%s" % [
		method.strip_edges().to_upper(),
		path_or_url.strip_edges(),
		ts,
		final_nonce,
		body_hash,
	]

	var sig_res: Result = hmac_sha256_hex(clean_secret, canonical)
	if sig_res.is_err():
		return sig_res

	var sig_hex: String = sig_res.value as String
	return Result.ok({
		"signature": sig_hex,
		"timestamp": str(ts),
		"nonce": final_nonce,
		"content_sha256": body_hash,
	})

#endregion


#region Internal Helpers

## 将 Variant 输入规范化为字节数组用于哈希与 HMAC 计算。
static func _to_bytes(data: Variant) -> PackedByteArray:
	if data is PackedByteArray:
		return data as PackedByteArray
	if data is String or data is StringName:
		return String(data).to_utf8_buffer()
	if data == null:
		return PackedByteArray()
	return str(data).to_utf8_buffer()

#endregion
