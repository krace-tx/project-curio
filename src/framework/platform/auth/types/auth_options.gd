class_name AuthOptions
extends BaseParams

## 认证登录配置参数契约实体。
##
## 定位：归属 framework/platform/auth/types，承载单次认证请求的首选渠道、票据策略、离线回退与远端网关端点。
## 核心流程：通过 create 与链式方法构造策略对象 -> 传入 AuthSystem 驱动平台取证与会话签发。
## 依赖边界：继承 BaseParams，零外部服务依赖。

#region Provider Constants
## 自动按当前桌面宿主环境择优选择渠道，优先探测 Steam，不可用时回退至本机游客。
const PROVIDER_AUTO: StringName = &"auto"
## Valve Steam 平台渠道标识。
const PROVIDER_STEAM: StringName = &"steam"
## 本机设备指纹派生离线游客渠道标识。
const PROVIDER_GUEST: StringName = &"guest"
#endregion

#region Options Properties
## 首选登录渠道标识。
var preferred_provider: StringName = PROVIDER_AUTO
## 在线渠道或远端网关不可达时是否允许降级为离线会话或本机游客。
var allow_offline_fallback: bool = true
## 是否向平台 SDK 申请在线验证票据，纯单机模式下关闭可实现零延迟登录。
var require_ticket: bool = true
## Steam getAuthTicketForWebApi 使用的服务端身份标识。
var steam_service_identity: String = "game_backend"
## 是否启用自建后端网关换票验签。
var use_remote_gateway: bool = false
## 自建后端登录换票接口路径或完整地址。
var exchange_endpoint: String = "/v1/auth/exchange"
## 自建后端刷新令牌接口路径或完整地址。
var refresh_endpoint: String = "/v1/auth/refresh"
## 平台 SDK 取证或网关请求的最大超时秒数。
var timeout_seconds: float = 8.0
#endregion


func _init(dict: Dictionary = {}) -> void:
	super(dict)


#region Fluent Builder API
## 创建并返回新的 AuthOptions 实例。
static func create(dict: Dictionary = {}) -> AuthOptions:
	return AuthOptions.new(dict)


## 链式设置首选登录平台渠道。
func with_provider(p_provider: StringName) -> AuthOptions:
	preferred_provider = p_provider
	return self


## 链式设置在线渠道或网关不可达时是否允许降级为离线会话或本机游客。
func with_offline_fallback(p_allow: bool) -> AuthOptions:
	allow_offline_fallback = p_allow
	return self


## 链式设置是否向平台 SDK 申请在线验证票据及 Steam 服务身份标识。
func with_require_ticket(p_require: bool, p_steam_identity: String = "game_backend") -> AuthOptions:
	require_ticket = p_require
	if not p_steam_identity.strip_edges().is_empty():
		steam_service_identity = p_steam_identity.strip_edges()
	return self


## 链式开启或关闭自建后端网关换票验证并配置端点路径。
func with_remote_gateway(
	p_enabled: bool,
	p_exchange_endpoint: String = "/v1/auth/exchange",
	p_refresh_endpoint: String = "/v1/auth/refresh"
) -> AuthOptions:
	use_remote_gateway = p_enabled
	if not p_exchange_endpoint.strip_edges().is_empty():
		exchange_endpoint = p_exchange_endpoint.strip_edges()
	if not p_refresh_endpoint.strip_edges().is_empty():
		refresh_endpoint = p_refresh_endpoint.strip_edges()
	return self


## 链式设置平台 SDK 异步取证的最大超时秒数。
func with_timeout(p_timeout_seconds: float) -> AuthOptions:
	timeout_seconds = maxf(0.5, p_timeout_seconds)
	return self
#endregion
