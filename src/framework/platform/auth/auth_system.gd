class_name AuthSystem
extends RefCounted

## 身份认证与会话管理公开门面服务。
##
## 定位：归属 framework/platform/auth，编排 Steam 与本机设备指纹游客登录、本地直通会话签发及可选的后端网关换票续期。
## 核心流程：login_auto_async 择优采集 AuthCredential -> 按配置执行本地直通或远端网关换票 -> 签发 AuthSession 并联动网络层鉴权头与时钟同步。
## 依赖边界：仅依赖 AuthOptions、AuthCredential、AuthSession、SteamAuthProvider、GuestAuthProvider、BaseNetworkClient、BaseFrameworkLogger 与 Result。

#region Signals
## 认证生命周期状态发生迁移时触发。
@warning_ignore("unused_signal")
signal state_changed(new_state: int, old_state: int)
## 登录或账号绑定成功并签发有效会话时触发。
@warning_ignore("unused_signal")
signal authenticated(session: AuthSession)
## 主动登出或会话被清除时触发。
@warning_ignore("unused_signal")
signal logged_out(reason: String)
## 登录或令牌刷新发生错误时触发。
@warning_ignore("unused_signal")
signal auth_error(error_code: String, message: String)
#endregion

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"auth"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"logger", &"net"]
#endregion

#region Enums & Error Codes
## 认证生命周期状态枚举。
enum State {
	UNAUTHENTICATED = 0,
	AUTHENTICATING = 1,
	AUTHENTICATED = 2,
	OFFLINE = 3,
	ERROR = 4,
}

## 自动按宿主平台择优渠道标识。
const PROVIDER_AUTO: StringName = AuthOptions.PROVIDER_AUTO
## Steam 平台渠道标识。
const PROVIDER_STEAM: StringName = AuthOptions.PROVIDER_STEAM
## 本机设备指纹游客渠道标识。
const PROVIDER_GUEST: StringName = AuthOptions.PROVIDER_GUEST

## 登录渠道标识为空或未注册。
const ERR_INVALID_PROVIDER: String = "Auth.InvalidProvider"
## 目标登录渠道在当前宿主环境不可用。
const ERR_PROVIDER_UNAVAILABLE: String = "Auth.ProviderUnavailable"
## 已有登录或绑定请求正在执行。
const ERR_ALREADY_AUTHENTICATING: String = "Auth.AlreadyAuthenticating"
## 向平台 SDK 请求票据超时。
const ERR_TICKET_TIMEOUT: String = "Auth.TicketTimeout"
## 平台 SDK 返回无效凭证。
const ERR_CREDENTIAL_FAILED: String = "Auth.CredentialFailed"
## 玩家主动取消授权。
const ERR_USER_CANCELLED: String = "Auth.UserCancelled"
## 远端认证网关不可达且禁用离线回退。
const ERR_GATEWAY_UNAVAILABLE: String = "Auth.GatewayUnavailable"
## 远端认证网关拒绝了平台票据。
const ERR_VERIFICATION_REJECTED: String = "Auth.VerificationRejected"
## 会话令牌续期失败。
const ERR_REFRESH_FAILED: String = "Auth.RefreshFailed"
## 游客账号升级绑定失败。
const ERR_LINK_FAILED: String = "Auth.LinkFailed"
#endregion

#region Dependencies & State
var _log_service: BaseFrameworkLogger = null
var _network_service: BaseNetworkClient = null
var _now_msec_provider: Callable = Callable()
var _server_time_sync_handler: Callable = Callable()

var _providers: Dictionary = {}
var _state: int = State.UNAUTHENTICATED
var _session: AuthSession = null
var _last_options: AuthOptions = null

var _default_use_remote_gateway: bool = false
var _default_exchange_endpoint: String = "/v1/auth/exchange"
var _default_refresh_endpoint: String = "/v1/auth/refresh"
#endregion


#region Lifecycle
func _init(
	log_service: BaseFrameworkLogger = null,
	network_service: BaseNetworkClient = null
) -> void:
	_log_service = log_service
	_network_service = network_service
	register_provider(SteamAuthProvider.new())
	register_provider(GuestAuthProvider.new())


## 绑定外部权威毫秒时间读取与服务端时间校准回调。
func bind_time_hooks(now_msec_provider: Callable, server_time_sync_handler: Callable = Callable()) -> void:
	_now_msec_provider = now_msec_provider
	_server_time_sync_handler = server_time_sync_handler


## 初始化已注册供给器并向网络客户端注入 401 自动续期回调。
func initialize() -> Result:
	for provider_key in _providers.keys():
		var provider: RefCounted = _providers[provider_key]
		if provider.has_method("setup"):
			provider.call("setup")

	if _network_service != null:
		_network_service.set_unauthorized_handler(_on_network_unauthorized_async)

	_set_state(State.UNAUTHENTICATED)
	_log_info("AuthSystem initialized. Available providers: %s" % [str(get_available_providers())])
	return Result.ok()


## 登出当前会话并销毁全部凭证供给器。
func dispose() -> void:
	logout("system_dispose")
	for provider_key in _providers.keys():
		var provider: RefCounted = _providers[provider_key]
		if provider.has_method("dispose"):
			provider.call("dispose")
	_providers.clear()
#endregion


#region Public Authentication API
## 按宿主环境自动择优登录，优先尝试 Steam，不可用或允许离线时平滑降级至本机游客。
func login_auto_async(options: AuthOptions = null) -> Result:
	var opts := _prepare_options(options)
	var preferred := opts.preferred_provider
	if preferred != PROVIDER_AUTO and not preferred.is_empty():
		var res := await login_with_provider_async(preferred, opts)
		if res.is_ok() or not opts.allow_offline_fallback or preferred == PROVIDER_GUEST:
			return res
		_log_warn("Preferred provider '%s' failed [%s]; falling back to Guest." % [String(preferred), res.error_message()])
		return await login_with_provider_async(PROVIDER_GUEST, opts)

	for provider_id: StringName in [PROVIDER_STEAM, PROVIDER_GUEST]:
		if not is_provider_available(provider_id):
			continue
		var res := await login_with_provider_async(provider_id, opts)
		if res.is_ok() or not opts.allow_offline_fallback:
			return res
	return Result.err_code(ERR_PROVIDER_UNAVAILABLE, "No available authentication provider succeeded.")


## 指定平台渠道标识发起异步登录。
func login_with_provider_async(provider_id: StringName, options: AuthOptions = null) -> Result:
	if _state == State.AUTHENTICATING:
		return Result.err_code(ERR_ALREADY_AUTHENTICATING, "An authentication request is already in progress.")

	var clean_id := provider_id if not provider_id.is_empty() else PROVIDER_GUEST
	if not _providers.has(clean_id):
		var msg := "Unregistered auth provider: '%s'." % String(clean_id)
		_emit_auth_error(ERR_INVALID_PROVIDER, msg)
		return Result.err_code(ERR_INVALID_PROVIDER, msg)

	var provider: RefCounted = _providers[clean_id]
	var opts := _prepare_options(options)
	if not bool(provider.call("is_available")):
		if opts.allow_offline_fallback and clean_id != PROVIDER_GUEST and is_provider_available(PROVIDER_GUEST):
			_log_warn("Provider '%s' unavailable; degrading to Guest." % String(clean_id))
			provider = _providers[PROVIDER_GUEST]
		else:
			var unavail_msg := "Auth provider '%s' is not available." % String(clean_id)
			_emit_auth_error(ERR_PROVIDER_UNAVAILABLE, unavail_msg)
			_set_state(State.ERROR)
			return Result.err_code(ERR_PROVIDER_UNAVAILABLE, unavail_msg)

	_set_state(State.AUTHENTICATING)
	var cred_res: Result = await provider.call("acquire_credential_async", opts)
	if cred_res.is_err():
		var active_pid: StringName = provider.call("get_provider_id")
		if opts.allow_offline_fallback and active_pid != PROVIDER_GUEST and is_provider_available(PROVIDER_GUEST):
			_log_warn("Credential acquisition on '%s' failed; falling back to Guest." % String(active_pid))
			cred_res = await (_providers[PROVIDER_GUEST] as RefCounted).call("acquire_credential_async", opts)
		if cred_res.is_err():
			_emit_auth_error(cred_res.error_code(), cred_res.error_message())
			_set_state(State.ERROR)
			return cred_res

	return await _verify_and_activate_credential_async(cred_res.value as AuthCredential, opts, "")


## 使用外部已构造的 AuthCredential 直接签发或换取会话。
func login_with_credential_async(credential: AuthCredential, options: AuthOptions = null) -> Result:
	if _state == State.AUTHENTICATING:
		return Result.err_code(ERR_ALREADY_AUTHENTICATING, "An authentication request is already in progress.")
	if credential == null or not credential.is_valid():
		var msg := "Provided AuthCredential is null or invalid."
		_emit_auth_error(ERR_CREDENTIAL_FAILED, msg)
		return Result.err_code(ERR_CREDENTIAL_FAILED, msg)

	var opts := _prepare_options(options)
	_set_state(State.AUTHENTICATING)
	return await _verify_and_activate_credential_async(credential, opts, "")


## 将当前游客会话升级绑定至正式平台账号并保留原游客账号标识。
func link_provider_async(target_provider_id: StringName, options: AuthOptions = null) -> Result:
	if _state == State.AUTHENTICATING:
		return Result.err_code(ERR_ALREADY_AUTHENTICATING, "An authentication request is already in progress.")
	if target_provider_id.is_empty() or target_provider_id == PROVIDER_GUEST:
		return Result.err_code(ERR_LINK_FAILED, "Cannot link account to empty or guest provider.")
	if not is_provider_available(target_provider_id):
		return Result.err_code(ERR_PROVIDER_UNAVAILABLE, "Target provider '%s' is unavailable for linking." % String(target_provider_id))

	var prev_account_id := _session.account_id if (_session != null and _session.is_guest) else ""
	var opts := _prepare_options(options)
	opts.allow_offline_fallback = false

	_set_state(State.AUTHENTICATING)
	var provider: RefCounted = _providers[target_provider_id]
	var cred_res: Result = await provider.call("acquire_credential_async", opts)
	if cred_res.is_err():
		_restore_state_from_session()
		return cred_res

	var credential := cred_res.value as AuthCredential
	if not prev_account_id.is_empty():
		credential.metadata["linked_from_account_id"] = prev_account_id

	var verify_res := await _verify_and_activate_credential_async(credential, opts, prev_account_id)
	if verify_res.is_err():
		_restore_state_from_session()
	return verify_res


## 使用当前会话的刷新令牌向远端网关续期访问令牌。
func refresh_session_async() -> Result:
	if _session == null or not _session.is_valid():
		return Result.err_code(ERR_REFRESH_FAILED, "Cannot refresh: no active session.")
	if _session.refresh_token.strip_edges().is_empty():
		return Result.err_code(ERR_REFRESH_FAILED, "Current session has no refresh_token.")
	if _network_service == null:
		return Result.err_code(ERR_GATEWAY_UNAVAILABLE, "NetworkClient unavailable for token refresh.")

	var opts := _last_options if _last_options != null else _prepare_options(null)
	var endpoint := opts.refresh_endpoint.strip_edges() if not opts.refresh_endpoint.strip_edges().is_empty() else "/v1/auth/refresh"
	var net_res := await _network_service.http_post_async(endpoint, {
		"account_id": _session.account_id,
		"refresh_token": _session.refresh_token,
	})
	if net_res.is_err() or not (net_res.value is Dictionary):
		var err_msg := net_res.error_message() if net_res.is_err() else "invalid JSON"
		_emit_auth_error(ERR_REFRESH_FAILED, "Failed to refresh session token: %s" % err_msg)
		return Result.err_code(ERR_REFRESH_FAILED, "Failed to refresh session token: %s" % err_msg)

	var resp: Dictionary = net_res.value as Dictionary
	var payload: Dictionary = resp.get("data", resp) as Dictionary if resp.get("data") is Dictionary else resp
	var new_access := str(payload.get("access_token", "")).strip_edges()
	if new_access.is_empty():
		return Result.err_code(ERR_REFRESH_FAILED, "Refresh response missing access_token.")

	_session.access_token = new_access
	var new_refresh := str(payload.get("refresh_token", "")).strip_edges()
	if not new_refresh.is_empty():
		_session.refresh_token = new_refresh
	_session.expires_at_ms = int(payload.get("expires_at_ms", _session.expires_at_ms))
	var server_time_ms := int(payload.get("server_time_ms", 0))
	_session.issued_at_ms = server_time_ms if server_time_ms > 0 else maxi(0, _get_now_ms())
	_session.is_offline = false
	_sync_framework_services(_session, server_time_ms)
	_set_state(State.AUTHENTICATED)
	return Result.ok(_session)


## 登出当前会话并清理底层平台票据与网络鉴权头。
func logout(reason: String = "user_logout") -> void:
	for provider_key in _providers.keys():
		var provider: RefCounted = _providers[provider_key]
		if provider.has_method("cancel_pending"):
			provider.call("cancel_pending")

	var had_session := _session != null
	_session = null
	if _network_service != null:
		_network_service.clear_auth_token()
	_set_state(State.UNAUTHENTICATED)
	if had_session:
		logged_out.emit(reason)


## 配置默认是否启用远端认证网关换票及端点路径。
func set_remote_gateway_enabled(
	enabled: bool,
	exchange_endpoint: String = "/v1/auth/exchange",
	refresh_endpoint: String = "/v1/auth/refresh"
) -> void:
	_default_use_remote_gateway = enabled
	if not exchange_endpoint.strip_edges().is_empty():
		_default_exchange_endpoint = exchange_endpoint.strip_edges()
	if not refresh_endpoint.strip_edges().is_empty():
		_default_refresh_endpoint = refresh_endpoint.strip_edges()


## 注册或覆盖自定义平台凭证供给器实例。
func register_provider(provider: RefCounted) -> void:
	if provider == null or not provider.has_method("get_provider_id"):
		return
	var pid: StringName = provider.call("get_provider_id")
	if not pid.is_empty():
		_providers[pid] = provider


## 查询指定平台渠道在当前宿主环境是否可用。
func is_provider_available(provider_id: StringName) -> bool:
	if not _providers.has(provider_id):
		return false
	var provider: RefCounted = _providers[provider_id]
	return bool(provider.call("is_available"))


## 获取当前运行宿主下所有可用平台渠道标识列表。
func get_available_providers() -> Array[StringName]:
	var result: Array[StringName] = []
	for key in _providers.keys():
		var pid: StringName = key as StringName
		if is_provider_available(pid):
			result.append(pid)
	return result


## 返回当前认证状态枚举值。
func get_state() -> int:
	return _state


## 查询当前是否已持有有效登录会话。
func is_authenticated() -> bool:
	return (_state == State.AUTHENTICATED or _state == State.OFFLINE) and _session != null and _session.is_valid()


## 查询当前会话是否处于离线模式。
func is_offline_session() -> bool:
	return _session == null or _session.is_offline or _state == State.OFFLINE


## 查询当前会话是否为设备游客账号。
func is_guest_session() -> bool:
	return _session != null and _session.is_guest


## 获取当前活跃会话对象。
func get_session() -> AuthSession:
	return _session


## 获取当前登录账号唯一标识。
func get_account_id() -> String:
	return _session.account_id if _session != null else ""


## 获取当前活跃登录渠道标识。
func get_active_provider() -> StringName:
	return _session.provider if _session != null else &""


## 获取认证子系统运行时诊断字典。
func get_diagnostics() -> Dictionary:
	return {
		"state": State.keys()[clampi(_state, 0, State.size() - 1)],
		"account_id": get_account_id(),
		"provider": String(get_active_provider()),
		"is_offline": is_offline_session(),
		"is_guest": is_guest_session(),
		"remote_gateway_enabled": _default_use_remote_gateway,
		"available_providers": get_available_providers(),
	}
#endregion


#region Internal Session Issuance & Gateway Exchange
func _verify_and_activate_credential_async(
	credential: AuthCredential,
	opts: AuthOptions,
	linked_from_id: String
) -> Result:
	var now_ms := _get_now_ms()
	var issue_res: Result = (
		await _exchange_remote_gateway_async(credential, opts, now_ms)
		if opts.use_remote_gateway
		else _issue_local_session(credential, now_ms, credential.is_platform_offline or credential.provider == PROVIDER_GUEST)
	)
	if issue_res.is_err():
		_emit_auth_error(issue_res.error_code(), issue_res.error_message())
		_set_state(State.ERROR)
		return issue_res

	var info: Dictionary = issue_res.value
	var new_session: AuthSession = info["session"] as AuthSession
	var server_time_ms: int = int(info.get("server_time_ms", 0))
	if not linked_from_id.is_empty() and linked_from_id != new_session.account_id:
		new_session.linked_from_account_id = linked_from_id

	_session = new_session
	_last_options = opts
	_sync_framework_services(_session, server_time_ms)
	_set_state(State.OFFLINE if _session.is_offline else State.AUTHENTICATED)
	_log_info("Authenticated as '%s' [%s] via '%s' offline=%s" % [
		_session.display_name, _session.account_id, String(_session.provider), str(_session.is_offline)
	])
	authenticated.emit(_session)
	return Result.ok(_session)


static func _issue_local_session(credential: AuthCredential, now_ms: int, force_offline: bool) -> Result:
	var prefix := String(credential.provider).strip_edges().to_lower()
	var uid := credential.platform_user_id.strip_edges()
	var session := AuthSession.new({
		"account_id": "%s_%s" % [prefix, uid],
		"provider": credential.provider,
		"platform_user_id": uid,
		"platform_ticket": credential.raw_ticket,
		"display_name": credential.display_name if not credential.display_name.strip_edges().is_empty() else "Player",
		"avatar_url": credential.avatar_url,
		"issued_at_ms": maxi(0, now_ms),
		"is_offline": force_offline,
		"is_guest": credential.provider == PROVIDER_GUEST,
		"linked_from_account_id": str(credential.metadata.get("linked_from_account_id", "")),
	})
	return Result.ok({"session": session, "server_time_ms": 0})


func _exchange_remote_gateway_async(credential: AuthCredential, opts: AuthOptions, now_ms: int) -> Result:
	if credential.is_platform_offline or _network_service == null:
		if opts.allow_offline_fallback:
			return _issue_local_session(credential, now_ms, true)
		return Result.err_code(ERR_GATEWAY_UNAVAILABLE, "Remote auth gateway is unavailable while offline.")

	var endpoint := opts.exchange_endpoint.strip_edges() if not opts.exchange_endpoint.strip_edges().is_empty() else "/v1/auth/exchange"
	var net_res := await _network_service.http_post_async(endpoint, {
		"provider": String(credential.provider),
		"platform_user_id": credential.platform_user_id,
		"display_name": credential.display_name,
		"ticket": credential.raw_ticket,
		"metadata": credential.metadata,
	})
	if net_res.is_err():
		if net_res.is_retryable() and opts.allow_offline_fallback:
			return _issue_local_session(credential, now_ms, true)
		return Result.err_code(ERR_VERIFICATION_REJECTED, "Remote gateway rejected credential [%s]: %s" % [net_res.error_code(), net_res.error_message()])

	if not (net_res.value is Dictionary):
		return Result.err_code(ERR_VERIFICATION_REJECTED, "Invalid response format from auth gateway.")

	var resp: Dictionary = net_res.value as Dictionary
	var payload: Dictionary = resp.get("data", resp) as Dictionary if resp.get("data") is Dictionary else resp
	var account_id := str(payload.get("account_id", "")).strip_edges()
	if account_id.is_empty():
		account_id = "%s_%s" % [String(credential.provider).to_lower(), credential.platform_user_id]
	var server_time_ms := int(payload.get("server_time_ms", 0))
	var session := AuthSession.new({
		"account_id": account_id,
		"provider": credential.provider,
		"platform_user_id": credential.platform_user_id,
		"platform_ticket": credential.raw_ticket,
		"display_name": str(payload.get("display_name", credential.display_name)).strip_edges(),
		"avatar_url": str(payload.get("avatar_url", credential.avatar_url)),
		"access_token": str(payload.get("access_token", "")).strip_edges(),
		"refresh_token": str(payload.get("refresh_token", "")).strip_edges(),
		"expires_at_ms": int(payload.get("expires_at_ms", 0)),
		"issued_at_ms": server_time_ms if server_time_ms > 0 else maxi(0, now_ms),
		"is_offline": false,
		"is_guest": credential.provider == PROVIDER_GUEST,
	})
	return Result.ok({"session": session, "server_time_ms": server_time_ms})


func _sync_framework_services(session: AuthSession, server_time_ms: int) -> void:
	if _network_service != null:
		if session != null and session.has_access_token():
			_network_service.set_auth_token(session.access_token)
		else:
			_network_service.clear_auth_token()
	if _server_time_sync_handler.is_valid() and server_time_ms > 0:
		_server_time_sync_handler.call(server_time_ms)


func _on_network_unauthorized_async() -> Result:
	return await refresh_session_async()


func _prepare_options(options: AuthOptions) -> AuthOptions:
	if options != null:
		return options
	var opts := AuthOptions.new()
	opts.use_remote_gateway = _default_use_remote_gateway
	opts.exchange_endpoint = _default_exchange_endpoint
	opts.refresh_endpoint = _default_refresh_endpoint
	opts.require_ticket = _default_use_remote_gateway
	return opts


func _restore_state_from_session() -> void:
	if _session == null or not _session.is_valid():
		_set_state(State.UNAUTHENTICATED)
	else:
		_set_state(State.OFFLINE if _session.is_offline else State.AUTHENTICATED)


func _get_now_ms() -> int:
	if _now_msec_provider.is_valid():
		return int(_now_msec_provider.call())
	return int(Time.get_unix_time_from_system() * 1000.0)


func _set_state(new_state: int) -> void:
	if _state == new_state:
		return
	var old_state := _state
	_state = new_state
	state_changed.emit(new_state, old_state)


func _emit_auth_error(code: String, message: String) -> void:
	_log_error("[%s] %s" % [code, message])
	auth_error.emit(code, message)


func _log_info(message: String) -> void:
	if _log_service != null:
		_log_service.info("Auth", message)
	else:
		RawLog.write(LogLevel.INFO, "Auth", message)


func _log_warn(message: String) -> void:
	if _log_service != null:
		_log_service.warn("Auth", message)
	else:
		RawLog.write(LogLevel.WARN, "Auth", message)


func _log_error(message: String) -> void:
	if _log_service != null:
		_log_service.error("Auth", message)
	else:
		RawLog.write(LogLevel.ERROR, "Auth", message)
#endregion
