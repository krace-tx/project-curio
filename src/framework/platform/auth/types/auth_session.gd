class_name AuthSession
extends BaseParams

## 游戏运行期生效的认证会话实体。
##
## 定位：归属 framework/platform/auth/types，统一表达玩家当前权威账号标识、网络访问令牌与存档槽归属。
## 核心流程：由 AuthSystem 完成凭证校验后签发 -> 自动同步访问令牌至网络层并向业务层广播。
## 依赖边界：继承 BaseParams，仅引用 AuthOptions 渠道常量。

## 游戏内全局唯一账号标识。
var account_id: String = ""
## 当前登录的平台渠道标识。
var provider: StringName = AuthOptions.PROVIDER_GUEST
## 平台侧原始用户标识。
var platform_user_id: String = ""
## 平台 SDK 颁发的原始验证票据文本。
var platform_ticket: String = ""
## 玩家展示昵称。
var display_name: String = "Player"
## 玩家头像地址或标识。
var avatar_url: String = ""
## 后端签发的访问令牌，单机或离线模式下为空字符串。
var access_token: String = ""
## 后端签发的刷新令牌，供网络层 401 自动续期使用。
var refresh_token: String = ""
## 访问令牌过期 Unix 毫秒时间戳，0 表示永不过期。
var expires_at_ms: int = 0
## 会话签发 Unix 毫秒时间戳。
var issued_at_ms: int = 0
## 当前会话是否处于离线模式。
var is_offline: bool = false
## 当前会话是否为未绑定正式平台的设备游客账号。
var is_guest: bool = false
## 游客转正绑定前的原游客账号标识，供业务层迁移存档。
var linked_from_account_id: String = ""


func _init(dict: Dictionary = {}) -> void:
	super(dict)


## 判断当前会话是否具备有效账号标识。
func is_valid() -> bool:
	return not account_id.strip_edges().is_empty()


## 判断当前会话是否持有在线后端签发的访问令牌。
func has_access_token() -> bool:
	return not access_token.strip_edges().is_empty()


## 判断当前在线访问令牌在给定毫秒时间戳下是否已过期。
func is_token_expired(now_ms: int) -> bool:
	if expires_at_ms <= 0 or now_ms <= 0:
		return false
	return now_ms >= expires_at_ms
