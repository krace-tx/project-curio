## 局内可插拔玩法舞台通用装配基类。
##
## 定位：归属 src/game/gameplay/core，作为各按需分包局内玩法主场景的统一基座，物理隔离局外业务服务。
## 核心流程：由装配器前置调用 inject_stage_host 注入退局句柄 -> _on_enter 解析开局单或回退 F6 调试开局单 -> finish_stage_async 携带结算单退局。
## 依赖边界：仅依赖 BaseScene、GameRouter、GameplayLaunchSpec、GameplayExitReport、UIHost、BaseParams 与 Result，零局外业务服务耦合。
@abstract
class_name BaseGameplayStage
extends BaseScene

#region Private Host References & State
## 由模块装配器注入的业务路由器引用，仅用于退局提报结算单。
var _router: GameRouter = null
## 由模块装配器注入的通用界面宿主引用，用于局内唤起通用确认弹窗。
var _ui_host: UIHost = null
## 当前对局生效的纯数据开局单快照。
var _launch_spec: GameplayLaunchSpec = null
## 舞台正式进入场景树时的单调毫秒时间戳，用于自动统计单局时长。
var _enter_ticks_msec: int = 0
#endregion


#region Dependency Injection & Scene Lifecycle
## 由顶层模块装配器在场景入树后且在 _on_enter 触发前自动注入窄宿主能力。
func inject_stage_host(router: GameRouter, ui_host: UIHost) -> void:
	_router = router
	_ui_host = ui_host


## 接收路由传入的开局单，若在编辑器按 F6 单局直跑则自动构造默认调试开局单。
func _on_enter(params: BaseParams = null) -> void:
	_enter_ticks_msec = Time.get_ticks_msec()
	if params is GameplayLaunchSpec:
		_launch_spec = (params as GameplayLaunchSpec).clone() as GameplayLaunchSpec
	else:
		_launch_spec = _create_standalone_spec()
	await _on_stage_ready(_launch_spec)


## 舞台退栈销毁前主动断开宿主引用。
func _on_exit() -> void:
	_on_stage_teardown()
	_launch_spec = null
	_router = null
	_ui_host = null
#endregion


#region Subclass Protected Accessors & Hooks
## 获取当前对局只读开局单副本。
func get_launch_spec() -> GameplayLaunchSpec:
	return _launch_spec


## 获取宿主通用弹窗与提示管理器引用。
func get_ui_host() -> UIHost:
	return _ui_host


## 结束当前对局并提交纯数据结算报告，自动补齐模式标识与对局持续耗时。
func finish_stage_async(report: GameplayExitReport = null) -> Result:
	var final_report: GameplayExitReport = report if report != null else GameplayExitReport.new()
	if final_report.mode_id.is_empty() and _launch_spec != null:
		final_report.mode_id = _launch_spec.mode_id
	if final_report.duration_msec <= 0 and _enter_ticks_msec > 0:
		final_report.duration_msec = maxi(0, Time.get_ticks_msec() - _enter_ticks_msec)
	if _router == null:
		return Result.ok(final_report)
	return await _router.exit_gameplay_async(final_report)


## 供编辑器 F6 独立直跑当前舞台时生成默认测试开局单，子类可按玩法覆写默认载荷。
func _create_standalone_spec() -> GameplayLaunchSpec:
	var spec := GameplayLaunchSpec.new()
	spec.mode_id = _get_mode_id()
	spec.stage_address = get_scene_path()
	return spec


## 返回本玩法舞台对应的唯一模式标识。
@abstract
func _get_mode_id() -> StringName


## 开局单准备完毕后触发的子类异步装配入口。
@abstract
func _on_stage_ready(spec: GameplayLaunchSpec) -> void


## 舞台销毁前供子类回收局内仿真器与局部连接的钩子。
func _on_stage_teardown() -> void:
	pass
#endregion
