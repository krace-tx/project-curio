class_name GameAssembler
extends RefCounted

## 顶层游戏业务与宿主模块确定性装配器。
##
## 定位：归属 src/game/composition，作为全工程唯一同时可见 Framework、game/ui、game/services、game/router 与 game/scenes 的组合根。
## 核心流程：按拓扑顺序构造 UIHost、业务服务、路由表与路由器 -> 接通 CrossDomainWiring -> 注册 SceneRouter 前置注入器 -> 逆序优雅停机。
## 依赖边界：仅被同目录 GameManifest 持有，禁止任何下层模块反向引用本类。

#region Constants
## 装配器日志模块标签。
const _LOG_TAG: String = "Composition"
#endregion

#region Private State
## 宿主级通用弹窗与提示调度器。
var _ui_host: UIHost = null
## 游戏逻辑路由注册表。
var _route_table: RouteTable = null
## 游戏业务导航与分包调度路由器。
var _router: GameRouter = null
## 跨服务与宿主信号集中联线器。
var _wiring: CrossDomainWiring = null
## 已完成安装的常驻全局业务服务列表，停机时按逆序销毁。
var _installed_services: Array[BaseGameService] = []
## 当前装配器是否已完成初始化并处于激活态。
var _initialized: bool = false
#endregion


#region Public Accessors
## 获取宿主通用界面调度器实例。
func get_ui_host() -> UIHost:
	return _ui_host


## 获取游戏业务路由器实例。
func get_router() -> GameRouter:
	return _router


## 查询当前已安装的常驻业务服务数量。
func get_installed_service_count() -> int:
	return _installed_services.size()


## 判断装配器是否已完成初始化。
func is_initialized() -> bool:
	return _initialized
#endregion


#region Lifecycle - Assembly & Reverse Teardown
## 按固定拓扑顺序显式构造并预热宿主界面、全局业务服务、业务路由器与跨模块联线。
func initialize_async(_ctx: BootContext) -> Result:
	if _initialized:
		return Result.ok()

	_ui_host = UIHost.new(App.display, App.input, App.logger)
	_route_table = RouteTable.new()
	_register_routes(_route_table)

	var candidate_services: Array[BaseGameService] = _create_services()
	for service: BaseGameService in candidate_services:
		var init_res: Result = await service.initialize_async()
		if init_res.is_err():
			_log_error("Service '%s' init failed: %s" % [String(service.get_service_id()), init_res.error_message()])
			await shutdown_async()
			return init_res
		_installed_services.append(service)

	_router = GameRouter.new(App.scene, _route_table, App.asset, App.logger)
	_wiring = CrossDomainWiring.new()
	_wiring.attach(_ui_host, _router)
	_configure_cross_wiring(_wiring)

	if App.scene != null:
		App.scene.set_scene_injector(_inject_scene)

	_initialized = true
	_log_info("Game assembly ready with %d resident services." % _installed_services.size())
	return Result.ok()


## 按严格逆序拆解场景注入钩子、跨模块信号联线、路由器、业务服务与宿主界面。
func shutdown_async() -> void:
	if App.scene != null:
		App.scene.clear_scene_injector()

	if _wiring != null:
		_wiring.dispose()
		_wiring = null

	if _router != null:
		_router.dispose()
		_router = null

	if _route_table != null:
		_route_table.clear()
		_route_table = null

	for idx: int in range(_installed_services.size() - 1, -1, -1):
		var service: BaseGameService = _installed_services[idx]
		if service != null:
			await service.shutdown_async()
			service.dispose()
	_installed_services.clear()

	if _ui_host != null:
		_ui_host.dispose()
		_ui_host = null

	_initialized = false
#endregion


#region Extension Points for Concrete Game Wiring
## 构造具体游戏的常驻全局业务服务拓扑列表，按前置依赖从前向后排列。
func _create_services() -> Array[BaseGameService]:
	return []


## 向逻辑路由表集中登记全游戏局外常驻路由条目。
func _register_routes(_table: RouteTable) -> void:
	pass


## 在 CrossDomainWiring 中集中声明跨业务服务事件联动。
func _configure_cross_wiring(_cross_wiring: CrossDomainWiring) -> void:
	pass


## 在新场景入树后且在 _on_enter 触发前，按具体场景类型显式注入最小所需依赖。
func _inject_scene(scene: BaseScene) -> void:
	if scene is BaseGameplayStage:
		(scene as BaseGameplayStage).inject_stage_host(_router, _ui_host)
#endregion


#region Internal Logging
## 输出装配层信息日志。
func _log_info(message: String) -> void:
	if App.logger != null:
		App.logger.info(_LOG_TAG, message)
	else:
		RawLog.write(LogLevel.INFO, _LOG_TAG, message)


## 输出装配层错误日志。
func _log_error(message: String) -> void:
	if App.logger != null:
		App.logger.error(_LOG_TAG, message)
	else:
		RawLog.write(LogLevel.ERROR, _LOG_TAG, message)
#endregion
