class_name AuthCredential
extends BaseParams

## 平台原始身份凭证实体。
##
## 定位：归属 framework/platform/auth/types，承载由平台适配器采集的用户唯一标识、昵称与原始认证票据。
## 核心流程：由 SteamAuthProvider 或 GuestAuthProvider 产出 -> 交由 AuthSystem 执行本地直通或网关换票。
## 依赖边界：继承 BaseParams，仅引用 AuthOptions 渠道常量。

## 签发该凭证的平台渠道标识。
var provider: StringName = AuthOptions.PROVIDER_GUEST
## 平台侧唯一用户标识。
var platform_user_id: String = ""
## 平台侧玩家展示昵称。
var display_name: String = "Player"
## 平台侧头像地址或标识。
var avatar_url: String = ""
## 平台 SDK 签发的原始认证票据文本。
var raw_ticket: String = ""
## 底层平台票据句柄，供登出或销毁时释放。
var ticket_handle: int = 0
## 签发时平台客户端是否处于离线模式。
var is_platform_offline: bool = false
## 平台附加元数据字典。
var metadata: Dictionary = {}


func _init(dict: Dictionary = {}) -> void:
	super(dict)


## 判断当前凭证是否携带有效的渠道与平台用户标识。
func is_valid() -> bool:
	return not String(provider).is_empty() and not platform_user_id.strip_edges().is_empty()
