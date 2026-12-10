class_name GameRouter
extends RefCounted

## 游戏业务导航、前置守卫与进退局按需分包调度中枢。
##
## 定位：归属 src/game/router，封装在底层 SceneRouter 之上，统一管理逻辑路由跳转、鉴权守卫、进局分包挂载与退局结算解挂。
## 核心流程：校验路由守卫 -> 按需挂载 Addressables 分包组 -> 解析虚拟路径驱动 SceneRouter 切场 -> 退局结算并热卸载闲置纯资源分包。
## 依赖边界：仅依赖 RouteTable、GameplayLaunchSpec、GameplayExitReport、Addressables 及框架公开门面契约，零具体 Scene 类静态耦合。

#region Constants
## 业务路由器日志标签。
const _LOG_TAG: String = "GameRouter"
## 底层 SceneRouter 未注入错误码。
const ERR_SCENE_ROUTER_MISSING: String = "Router.SceneRouterMissing"
## 按需分包组下载或挂载失败错误码。
const ERR_GROUP_MOUNT_FAILED: String = "Router.GroupMountFailed"
## 路由守卫拦截且未配置回退路由错误码。
const ERR_AUTH_REQUIRED: String = "Router.AuthRequired"
#endregion

#region Private State
## 底层框架场景栈路由器引用。
var _scene_router: SceneRouter = null
## 逻辑路由注册表引用。
var _route_table: RouteTable = null
## 底层资产缓存系统引用，用于退局清理非钉住缓存。
var _asset_system: BaseAssetSystem = null
## 框架分级日志引用。
var _logger: BaseFrameworkLogger = null
## 绑定路由器生命周期的异步任务作用域。
var _task_scope: TaskScope = null
## 当前激活的局内开局单快照，处于局外时为 null。
var _active_launch_spec: GameplayLaunchSpec = null
## 退局未指定返回路由时采用的默认局外路由标识。
var _default_return_route_id: StringName = &""
## 鉴权守卫未通过时自动重定向的登录或首屏路由标识。
var _auth_fallback_route_id: StringName = &""
## 可选注入的登录态校验回调，签名为 func() -> bool。
var _auth_guard: Callable = Callable()
## 可选注入的退局结算分发回调，签名为 func(report: GameplayExitReport) -> Result。
var _report_handler: Callable = Callable()
#endregion


#region Lifecycle & Hook Wiring
## 显式注入底层场景路由器、逻辑路由表、资产系统与日志门面。
func _init(
	scene_router: SceneRouter,
	route_table: RouteTable,
	asset_system: BaseAssetSystem = null,
	logger: BaseFrameworkLogger = null
) -> void:
	_scene_router = scene_router
	_route_table = route_table
	_asset_system = asset_system
	_logger = logger
	_task_scope = TaskScope.new(null, "GameRouter", false)


## 配置退局在未显式指定返回目标时回退的默认局外路由标识。
func set_default_return_route(route_id: StringName) -> void:
	_default_return_route_id = route_id


## 注入登录鉴权守卫回调与未登录时的重定向路由标识。
func set_auth_guard(guard: Callable, fallback_route_id: StringName = &"") -> void:
	_auth_guard = guard
	_auth_fallback_route_id = fallback_route_id


## 注入局内结算单落盘处理回调，在退局切回局外前执行。
func set_gameplay_report_handler(handler: Callable) -> void:
	_report_handler = handler


## 释放任务作用域、取消飞行中导航协程并清空全部外部引用。
func dispose() -> void:
	if _task_scope != null:
		_task_scope.dispose("GameRouter disposed.")
		_task_scope = null
	_active_launch_spec = null
	_auth_guard = Callable()
	_report_handler = Callable()
	_scene_router = null
	_route_table = null
	_asset_system = null
	_logger = null
#endregion


#region Out-of-Match Navigation
## 按逻辑路由标识执行守卫校验、分包挂载与场景替换或压栈跳转。
func navigate_async(
	route_id: StringName,
	params: BaseParams = null,
	push_stack: bool = false
) -> Result:
	if _scene_router == null or _route_table == null:
		return Result.err_code(ERR_SCENE_ROUTER_MISSING, "GameRouter is not bound to SceneRouter or RouteTable.")

	var route_res: Result = _route_table.find_route(route_id)
	if route_res.is_err():
		return route_res
	var entry: Dictionary = route_res.value as Dictionary

	if bool(entry.get("requires_auth", false)) and not _passes_auth_guard():
		if not _auth_fallback_route_id.is_empty() and _auth_fallback_route_id != route_id:
			return await navigate_async(_auth_fallback_route_id, params, false)
		return Result.err_code(ERR_AUTH_REQUIRED, "Authentication required for route '%s'." % String(route_id))

	var groups: PackedStringArray = entry.get("required_groups", PackedStringArray()) as PackedStringArray
	var mount_res: Result = await _ensure_groups_mounted_async(groups, String(entry.get("address", "")))
	if mount_res.is_err():
		return mount_res

	var path_res: Result = RouteTable.resolve_scene_path(String(entry.get("address", "")))
	if path_res.is_err():
		return path_res

	var target_path: String = String(path_res.value)
	var transition: int = int(entry.get("transition", SceneTransitionType.AUTO))
	if push_stack:
		return await _scene_router.push(target_path, params, transition)
	return await _scene_router.replace(target_path, params, transition)


## 响应系统返回请求，当场景栈深度大于 1 时弹出栈顶场景。
func handle_back_request_async(params: BaseParams = null) -> Result:
	if _scene_router == null:
		return Result.err_code(ERR_SCENE_ROUTER_MISSING, "SceneRouter is unavailable.")
	if _scene_router.depth() <= 1:
		return Result.ok()
	return await _scene_router.pop(params)
#endregion


#region Gameplay Session Routing & Pack Slicing
## 接收纯数据开局单，按单挂载局内玩法与资源分包并无黑幕切换至局内舞台。
func enter_gameplay_async(spec: GameplayLaunchSpec) -> Result:
	if _scene_router == null:
		return Result.err_code(ERR_SCENE_ROUTER_MISSING, "SceneRouter is unavailable.")
	if spec == null:
		return Result.err_code(GameplayLaunchSpec.ERR_INVALID_SPEC, "GameplayLaunchSpec is null.")
	var valid_res: Result = spec.validate()
	if valid_res.is_err():
		return valid_res

	var mount_res: Result = await _ensure_groups_mounted_async(spec.required_groups, spec.stage_address)
	if mount_res.is_err():
		return mount_res

	var path_res: Result = RouteTable.resolve_scene_path(spec.stage_address)
	if path_res.is_err():
		return path_res

	_active_launch_spec = spec.clone() as GameplayLaunchSpec
	var nav_res: Result = await _scene_router.replace(
		String(path_res.value),
		_active_launch_spec,
		SceneTransitionType.CLEAN_PLATE
	)
	if nav_res.is_err():
		_active_launch_spec = null
	return nav_res


## 接收局内结算单完成业务分发，切回局外目标路由并热卸载零引用的纯资源分包。
func exit_gameplay_async(report: GameplayExitReport) -> Result:
	var final_report: GameplayExitReport = _normalize_exit_report(report)
	await _dispatch_exit_report_async(final_report)

	var return_route: StringName = _resolve_return_route(final_report)
	_active_launch_spec = null

	var nav_res: Result = Result.ok()
	if _can_navigate_to_route(return_route):
		nav_res = await navigate_async(return_route, final_report, false)

	_reclaim_unpinned_packs()
	return nav_res


## 获取当前进行中的对局开局单克隆副本，处于局外时返回 null。
func get_active_launch_spec() -> GameplayLaunchSpec:
	return _active_launch_spec.clone() as GameplayLaunchSpec if _active_launch_spec != null else null
#endregion


#region Internal Helpers
## 归一化退局结算报告并自动回填当前对局模式标识。
func _normalize_exit_report(report: GameplayExitReport) -> GameplayExitReport:
	var final_report: GameplayExitReport = report if report != null else GameplayExitReport.new()
	if final_report.mode_id.is_empty() and _active_launch_spec != null:
		final_report.mode_id = _active_launch_spec.mode_id
	return final_report


## 调用已注册的结算单落盘处理器并在失败时记录告警。
func _dispatch_exit_report_async(report: GameplayExitReport) -> void:
	if not _report_handler.is_valid():
		return
	var settle_res: Variant = await _report_handler.call(report)
	if settle_res is Result and (settle_res as Result).is_err():
		_log_warn("Gameplay report handler returned error: %s" % (settle_res as Result).error_message())


## 判断目标返回路由是否非空且已在路由表中注册。
func _can_navigate_to_route(route_id: StringName) -> bool:
	return not route_id.is_empty() and _route_table != null and _route_table.has_route(route_id)


## 清理非钉住资产缓存并热卸载零活跃引用的纯资源按需分包。
func _reclaim_unpinned_packs() -> void:
	if _asset_system != null:
		_asset_system.purge_unpinned()
	Addressables.unmount_unused_groups()
## 校验当前是否满足登录鉴权守卫条件。
func _passes_auth_guard() -> bool:
	if not _auth_guard.is_valid():
		return true
	return bool(_auth_guard.call())


## 按顺序确保显式声明的分包组与目标寻址键所属分包组全部挂载就绪。
func _ensure_groups_mounted_async(groups: PackedStringArray, target_address: String) -> Result:
	for group_str: String in groups:
		var clean_gid: String = group_str.strip_edges()
		if not clean_gid.is_empty() and not await Addressables.ensure_group_ready_async(StringName(clean_gid)):
			return Result.err_code(ERR_GROUP_MOUNT_FAILED, "Failed to mount group '%s'." % clean_gid)

	var owner_group: StringName = Addressables.resolve_group(StringName(target_address.strip_edges()))
	if not owner_group.is_empty() and not await Addressables.ensure_group_ready_async(owner_group):
		return Result.err_code(ERR_GROUP_MOUNT_FAILED, "Failed to mount owning group '%s'." % String(owner_group))
	return Result.ok()


## 按结算单覆写、开局单声明、全局默认返回路由三级优先级解析退局目标路由。
func _resolve_return_route(report: GameplayExitReport) -> StringName:
	if report != null and not report.return_route_id.is_empty():
		return report.return_route_id
	if _active_launch_spec != null and not _active_launch_spec.return_route_id.is_empty():
		return _active_launch_spec.return_route_id
	return _default_return_route_id


## 输出路由器告警日志。
func _log_warn(message: String) -> void:
	if _logger != null:
		_logger.warn(_LOG_TAG, message)
	else:
		RawLog.write(LogLevel.WARN, _LOG_TAG, message)
#endregion
