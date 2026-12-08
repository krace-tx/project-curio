class_name CryptoCipher
extends RefCounted

## AES-256-CBC 与 HMAC-SHA256 认证加密信封处理器。[br]
##
## 定位：归属 core/crypto 密码学层，专职实现 Encrypt-then-MAC 认证加密信封 FWKE 的字节流与文本加解密。[br]
## 核心流程：派生独立加密与认证子密钥 -> 随机 IV + PKCS#7 填充加密 -> 尾部附加 HMAC -> 解密前恒定时间验签拦截篡改。[br]
## 依赖边界：仅依赖 CryptoDigest、Result、FrameworkError 与引擎 AESContext。

#region Constants & Error Codes

## 认证加密二进制信封 4 字节魔数头
const CIPHER_MAGIC: String = "FWKE"
## AES-256 标准密钥字节长度
const AES_KEY_SIZE: int = 32
## AES 分组块与 CBC IV 字节长度
const AES_BLOCK_SIZE: int = 16
## 信封固定头长度，4 字节魔数加 16 字节随机 IV
const _CIPHER_HEADER_SIZE: int = 4 + AES_BLOCK_SIZE
## 最小合法密文长度，20 字节头加至少 1 块密文加 32 字节 MAC
const _CIPHER_MIN_SIZE: int = _CIPHER_HEADER_SIZE + AES_BLOCK_SIZE + CryptoDigest.HMAC_SHA256_SIZE

## 口令为空错误码
const ERR_EMPTY_KEY: String = CryptoDigest.ERR_EMPTY_KEY
## 参数非法错误码
const ERR_INVALID_PARAM: String = CryptoDigest.ERR_INVALID_PARAM
## 加密执行失败错误码
const ERR_ENCRYPT_FAILED: String = "Crypto.EncryptFailed"
## 解密格式或引擎执行失败错误码
const ERR_DECRYPT_FAILED: String = "Crypto.DecryptFailed"
## 密文签名校验失败或数据遭篡改错误码
const ERR_TAMPERED: String = "Crypto.Tampered"

#endregion


#region Public API

## 使用 AES-256-CBC 与 HMAC-SHA256 将明文字节流封装为防篡改 FWKE 密文信封。[br]
## [param plain_bytes] 待加密明文字节数组。[br]
## [param passphrase] 非空加密口令。[br]
## 返回 [Result]，成功时值为密文 [PackedByteArray]。
static func encrypt_bytes(plain_bytes: PackedByteArray, passphrase: String) -> Result:
	var clean_pass: String = passphrase.strip_edges()
	if clean_pass.is_empty():
		return Result.err_ex(
			ERR_EMPTY_KEY,
			"AES-256 encrypt failed: passphrase cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var enc_key: PackedByteArray = CryptoDigest.derive_subkey(clean_pass, "aes_enc")
	var mac_key: PackedByteArray = CryptoDigest.derive_subkey(clean_pass, "hmac_auth")
	var iv: PackedByteArray = CryptoDigest.random_bytes(AES_BLOCK_SIZE)
	var padded: PackedByteArray = _pkcs7_pad(plain_bytes, AES_BLOCK_SIZE)

	var aes: AESContext = AESContext.new()
	var start_err: Error = aes.start(AESContext.MODE_CBC_ENCRYPT, enc_key, iv)
	if start_err != OK:
		return Result.err_ex(
			ERR_ENCRYPT_FAILED,
			"AES-256 encrypt failed: AESContext.start returned %d." % start_err,
			{"engine_error": start_err},
			false,
			start_err,
			FrameworkError.CATEGORY_IO
		)

	var cipher_body: PackedByteArray = aes.update(padded)
	aes.finish()

	if cipher_body.size() != padded.size():
		return Result.err_ex(
			ERR_ENCRYPT_FAILED,
			"AES-256 encrypt failed: incomplete cipher output %d of %d bytes." % [cipher_body.size(), padded.size()],
			{},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)

	var envelope: PackedByteArray = PackedByteArray()
	envelope.append_array(CIPHER_MAGIC.to_ascii_buffer())
	envelope.append_array(iv)
	envelope.append_array(cipher_body)

	var mac: PackedByteArray = CryptoDigest.hmac_sha256_raw(mac_key, envelope)
	envelope.append_array(mac)
	return Result.ok(envelope)


## 验证尾部 HMAC 签名并解密由 [method encrypt_bytes] 生成的 FWKE 密文信封。[br]
## [param cipher_bytes] 待解密的认证密文信封。[br]
## [param passphrase] 非空解密口令。[br]
## 返回 [Result]，成功时值为明文 [PackedByteArray]。
static func decrypt_bytes(cipher_bytes: PackedByteArray, passphrase: String) -> Result:
	var clean_pass: String = passphrase.strip_edges()
	var header_res: Result = _validate_cipher_envelope(cipher_bytes, clean_pass)
	if header_res.is_err():
		return header_res
	var mac_offset: int = int(header_res.value)

	var enc_key: PackedByteArray = CryptoDigest.derive_subkey(clean_pass, "aes_enc")
	var mac_key: PackedByteArray = CryptoDigest.derive_subkey(clean_pass, "hmac_auth")
	var expected_mac: PackedByteArray = CryptoDigest.hmac_sha256_raw(mac_key, cipher_bytes.slice(0, mac_offset))
	var received_mac: PackedByteArray = cipher_bytes.slice(mac_offset, cipher_bytes.size())
	if not CryptoDigest.constant_time_compare(expected_mac, received_mac):
		return Result.err_ex(
			ERR_TAMPERED,
			"AES-256 decrypt failed: HMAC authentication failed.",
			{},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	var aes: AESContext = AESContext.new()
	var start_err: Error = aes.start(AESContext.MODE_CBC_DECRYPT, enc_key, cipher_bytes.slice(4, _CIPHER_HEADER_SIZE))
	if start_err != OK:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"AES-256 decrypt failed: AESContext.start returned %d." % start_err,
			{"engine_error": start_err},
			false,
			start_err,
			FrameworkError.CATEGORY_IO
		)

	var padded_plain: PackedByteArray = aes.update(cipher_bytes.slice(_CIPHER_HEADER_SIZE, mac_offset))
	aes.finish()
	return _pkcs7_unpad(padded_plain, AES_BLOCK_SIZE)


## 将 UTF-8 文本加密并编码为 Base64 字符串。[br]
## [param plain_text] 待加密文本。[br]
## [param passphrase] 非空加密口令。
static func encrypt_text(plain_text: String, passphrase: String) -> Result:
	var enc_res: Result = encrypt_bytes(plain_text.to_utf8_buffer(), passphrase)
	if enc_res.is_err():
		return enc_res
	var cipher_bytes: PackedByteArray = enc_res.value as PackedByteArray
	return Result.ok(Marshalls.raw_to_base64(cipher_bytes))


## 从 Base64 密文字符串解密还原 UTF-8 文本。[br]
## [param cipher_base64] 非空 Base64 密文。[br]
## [param passphrase] 非空解密口令。
static func decrypt_text(cipher_base64: String, passphrase: String) -> Result:
	var clean_b64: String = cipher_base64.strip_edges()
	if clean_b64.is_empty():
		return Result.err_ex(
			ERR_INVALID_PARAM,
			"Decrypt text failed: cipher_base64 cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var cipher_bytes: PackedByteArray = Marshalls.base64_to_raw(clean_b64)
	if cipher_bytes.is_empty():
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"Decrypt text failed: invalid base64 input.",
			{},
			false,
			ERR_PARSE_ERROR,
			FrameworkError.CATEGORY_VALIDATION
		)

	var dec_res: Result = decrypt_bytes(cipher_bytes, passphrase)
	if dec_res.is_err():
		return dec_res
	var plain_bytes: PackedByteArray = dec_res.value as PackedByteArray
	return Result.ok(plain_bytes.get_string_from_utf8())


## 判断字节流是否携带 FWKE 认证加密信封头与最小合法长度。[br]
## [param bytes] 待嗅探的字节数组。
static func is_encrypted_envelope(bytes: PackedByteArray) -> bool:
	if bytes.size() < _CIPHER_MIN_SIZE:
		return false
	return bytes.slice(0, 4).get_string_from_ascii() == CIPHER_MAGIC

#endregion


#region Internal Helpers

## 校验密文信封口令、最小长度、魔数头与分组对齐边界，返回 MAC 起始偏移量。
static func _validate_cipher_envelope(cipher_bytes: PackedByteArray, clean_pass: String) -> Result:
	if clean_pass.is_empty():
		return Result.err_ex(
			ERR_EMPTY_KEY,
			"AES-256 decrypt failed: passphrase cannot be empty.",
			{},
			false,
			null,
			FrameworkError.CATEGORY_PARAM
		)

	var total_size: int = cipher_bytes.size()
	if total_size < _CIPHER_MIN_SIZE:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"AES-256 decrypt failed: cipher buffer too short %d bytes, min %d." % [total_size, _CIPHER_MIN_SIZE],
			{"size": total_size},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	if cipher_bytes.slice(0, 4).get_string_from_ascii() != CIPHER_MAGIC:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"AES-256 decrypt failed: unrecognized cipher magic header.",
			{},
			false,
			ERR_FILE_UNRECOGNIZED,
			FrameworkError.CATEGORY_VALIDATION
		)

	var mac_offset: int = total_size - CryptoDigest.HMAC_SHA256_SIZE
	var cipher_payload_len: int = mac_offset - _CIPHER_HEADER_SIZE
	if cipher_payload_len <= 0 or (cipher_payload_len % AES_BLOCK_SIZE) != 0:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"AES-256 decrypt failed: unaligned cipher block length %d." % cipher_payload_len,
			{"cipher_payload_len": cipher_payload_len},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(mac_offset)


## 按 PKCS#7 规范对明文执行分组对齐填充。
static func _pkcs7_pad(data: PackedByteArray, block_size: int) -> PackedByteArray:
	var pad_len: int = block_size - (data.size() % block_size)
	if pad_len <= 0:
		pad_len = block_size
	var out: PackedByteArray = data.duplicate()
	var old_size: int = out.size()
	out.resize(old_size + pad_len)
	for i in range(old_size, old_size + pad_len):
		out[i] = pad_len
	return out


## 按恒定形态校验并剥离 PKCS#7 填充字节，避免填充长度侧信道泄漏。
static func _pkcs7_unpad(padded: PackedByteArray, block_size: int) -> Result:
	var total: int = padded.size()
	if total == 0 or (total % block_size) != 0:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"PKCS#7 unpad failed: invalid buffer size %d." % total,
			{"size": total},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	var pad_len: int = padded[total - 1]
	if pad_len < 1 or pad_len > block_size or pad_len > total:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"PKCS#7 unpad failed: invalid padding byte %d." % pad_len,
			{"pad_len": pad_len},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	var bad_pad: int = 0
	for i in range(total - pad_len, total):
		bad_pad |= (padded[i] ^ pad_len)

	if bad_pad != 0:
		return Result.err_ex(
			ERR_DECRYPT_FAILED,
			"PKCS#7 unpad failed: corrupted padding bytes.",
			{},
			false,
			ERR_FILE_CORRUPT,
			FrameworkError.CATEGORY_VALIDATION
		)

	return Result.ok(padded.slice(0, total - pad_len))

#endregion
