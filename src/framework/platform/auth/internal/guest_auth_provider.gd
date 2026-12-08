class_name GuestAuthProvider
extends RefCounted

## 本机硬件设备指纹离线游客凭证供给器。
##
## 定位：归属 framework/platform/auth/internal，基于设备硬件指纹确定性派生唯一游客标识，作为无第三方平台时的零阻塞保底身份源。
## 核心流程：调用 CryptoDigest.derive_passphrase 提取设备绑定哈希 -> 截取 16 位十六进制短标识组装离线 AuthCredential。
## 依赖边界：仅依赖 AuthOptions、AuthCredential、CryptoDigest 与 Result。

## 游客指纹密钥派生领域盐值常量。
const _GUEST_KEY_DOMAIN: String = "framework:auth:guest_identity:v1"


## 初始化供给器钩子。
func setup() -> void:
	pass


## 销毁供给器钩子。
func dispose() -> void:
	pass


## 取消挂起请求钩子。
func cancel_pending() -> void:
	pass


## 返回游客渠道标识。
func get_provider_id() -> StringName:
	return AuthOptions.PROVIDER_GUEST


## 返回游客渠道可读名称。
func get_provider_name() -> String:
	return "Device Guest Identity"


## 本机游客渠道始终可用。
func is_available() -> bool:
	return true


## 基于当前设备指纹生成离线游客凭证。
func acquire_credential_async(_options: AuthOptions) -> Result:
	var derived_hex := CryptoDigest.derive_passphrase(_GUEST_KEY_DOMAIN, "guest_identity", true)
	var short_uid := derived_hex.substr(0, 16) if derived_hex.length() >= 16 else "local_default"
	var credential := AuthCredential.new({
		"provider": AuthOptions.PROVIDER_GUEST,
		"platform_user_id": short_uid,
		"display_name": "Player_%s" % short_uid.substr(0, 6).to_upper(),
		"raw_ticket": derived_hex,
		"is_platform_offline": true,
		"metadata": {
			"os": OS.get_name(),
		}
	})
	return Result.ok(credential)
