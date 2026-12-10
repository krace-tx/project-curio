class_name BootPipeline
extends BaseStandaloneBoot

## 应用级单飞幂等冷启动编排引擎。
##
## 定位：作为冷启主场景与编辑器单场景调试共用的唯一启动调度器，驱动有序 BaseBootStep 管线并采集诊断耗时。
## 核心流程：构建步骤链 -> 单飞防重入执行 -> 按关键级别熔断或降级 -> 就绪后释放临时步骤链并支持断点重试。
## 依赖边界：归属 src/game/bootstrap，仅依赖本目录契约、内建步骤与框架公开门面 App。

#region Signals
## 单个启动步骤执行结束时触发。
signal step_completed(step_id: StringName, elapsed_ms: int, result: Result)

## 整条冷启动流水线执行结束时触发。
signal boot_finished(result: Result)
#endregion


#region Constants & Shared Instance
## 默认全局冷启动配置资源路径。
const DEFAULT_BOOT_CONFIG_PATH: String = "res://src/game/bootstrap/configs/boot_config.tres"

## 启动编排日志模块标签。
const _LOG_TAG: String = "Boot"

## 外部主动取消冷启动时返回的错误码。
const _ERR_CANCELLED: String = "Boot.Cancelled"

## 单飞等待结束但未产出有效结果时的兜底错误码。
const _ERR_NO_RESULT: String = "Boot.NoResult"

## 进程级共享冷启动编排器单例，供主场景与单场景独立运行共用。
static var _shared: BootPipeline = null
#endregion


#region Public Properties & Private State
## 当前冷启动运行态快照只读视图。
var state: BootState:
	get:
		return _state

## 当前冷启动上下文工作台只读视图。
var context: BootContext:
	get:
		return _context

var _state: BootState = BootState.new()               ## 内部维护的冷启运行态快照实例
var _context: BootContext = BootContext.new()         ## 当前冷启会话共享上下文工作台
var _extra_steps: Array[BaseBootStep] = []            ## 外部按序追加的自定义冷启步骤集合
var _active_steps: Array[BaseBootStep] = []           ## 运行期步骤链缓存，就绪后立即释放
var _save_passphrase_provider: Callable = Callable()  ## 运行时核心存档加密口令提供回调
var _last_result: Result = null                       ## 最近一次完整冷启或重试产出的结果缓存
var _healthy_confirmed: bool = false                  ## 本进程是否已完成本地热更看门狗健康确认
#endregion


#region Static Shared Facade
## 获取进程级共享冷启动编排器实例，供主场景与单场景独立运行共享幂等状态。
static func shared() -> BootPipeline:
	if _shared == null:
		_shared = BootPipeline.new()
	return _shared


## 确保框架内核与应用冷启装配已就绪，重复或并发调用自动单飞幂等复用结果。
static func ensure_ready_async(boot_config: BootConfig = null, token: CancellationToken = null) -> Result:
	return await shared().run_async(boot_config, token)


## 重置进程级共享实例引用，仅用于自动化测试隔离。
static func reset_shared() -> void:
	_shared = null
#endregion


#region Registration & Queries
## 实现 BaseStandaloneBoot 契约，供 App 在编辑器 F6 单场景直跑时自动拉起完整冷启装配链。
func run_standalone_async() -> Result:
	return await BootPipeline.ensure_ready_async()


## 追加一个自定义冷启动步骤，按先注册先执行顺序挂接在内建步骤之后。
func register_step(step: BaseBootStep) -> void:
	if step == null:
		return
	var target_id: StringName = step.get_step_id()
	for existing: BaseBootStep in _extra_steps:
		if existing.get_step_id() == target_id:
			return
	_extra_steps.append(step)


## 注入核心存档加密口令提供回调，避免在公开环境配置资产中存储明文口令。
func set_save_passphrase_provider(provider: Callable) -> void:
	_save_passphrase_provider = provider


## 查询当前冷启动流水线是否已完成全部关键步骤并处于就绪态。
func is_ready() -> bool:
	return _state.phase == BootState.Phase.READY


## 导出冷启动编排器完整诊断快照字典。
func get_diagnostics() -> Dictionary:
	var diag: Dictionary = _state.to_diagnostics()
	diag["healthy_confirmed"] = _healthy_confirmed
	diag["entry_scene_path"] = _context.resolve_entry_scene_path()
	diag["patch_rolled_back"] = _context.patch_rolled_back
	diag["patch_mounted_count"] = _context.patch_mounted_packs.size()
	return diag
#endregion


#region Execution & Watchdog
## 执行完整冷启动装配流程，并发调用自动单飞合并，已就绪时直接返回成功。
func run_async(boot_config: BootConfig = null, token: CancellationToken = null) -> Result:
	if _state.phase == BootState.Phase.READY and _last_result != null:
		return _last_result
	if _state.phase == BootState.Phase.RUNNING:
		var waited: Result = await boot_finished
		return waited if waited != null else Result.err_code(_ERR_NO_RESULT, "Boot pipeline finished without result.")

	_prepare_context(boot_config, token)
	_active_steps = _build_step_chain()
	_state.reset()
	_state.total_steps = _active_steps.size()
	return await _execute_from_index_async(0)


## 从上次失败的关键步骤继续重试，未处于失败态时回退为常规启动。
func retry_async(token: CancellationToken = null) -> Result:
	if _state.phase != BootState.Phase.FAILED or _state.step_index < 0:
		return await run_async(_context.boot_config, token)
	if token != null:
		_context.cancel_token = token
	return await _execute_from_index_async(_state.step_index)


## 在首屏稳定渲染后幂等确认本次冷启动健康，推进热更新看门狗基线并回收陈旧补丁。
func confirm_boot_healthy() -> Result:
	if _healthy_confirmed:
		return Result.ok()
	_healthy_confirmed = true
	if App.patch == null or _context.env_config == null or not _context.env_config.patch_enabled:
		return Result.ok()
	var res: Result = App.patch.confirm_boot_healthy()
	if res.is_err():
		_healthy_confirmed = false
		_log(LogLevel.WARN, "Confirm boot healthy failed: %s" % res.error_message())
	return res
#endregion


#region Internal Orchestration
## 初始化本次冷启动工作台上下文并注入配置与口令提供器。
func _prepare_context(boot_config: BootConfig, token: CancellationToken) -> void:
	_context = BootContext.new()
	_context.boot_config = boot_config if boot_config != null else _load_default_boot_config()
	_context.cancel_token = token
	_context.save_passphrase_provider = _save_passphrase_provider


## 加载默认冷启动本体配置资源，缺失时回退空默认实例。
func _load_default_boot_config() -> BootConfig:
	if ResourceLoader.exists(DEFAULT_BOOT_CONFIG_PATH):
		var loaded: BootConfig = ResourceLoader.load(DEFAULT_BOOT_CONFIG_PATH) as BootConfig
		if loaded != null:
			return loaded
	return BootConfig.new()


## 组装内建 5 步核心冷启链与外部追加的扩展步骤。
func _build_step_chain() -> Array[BaseBootStep]:
	var chain: Array[BaseBootStep] = [
		FrameworkBootStep.new(),
		EnvBootStep.new(),
		PatchMountBootStep.new(),
		ManifestBootStep.new(),
		ShaderWarmupBootStep.new(),
	]
	chain.append_array(_extra_steps)
	return chain


## 从指定步骤下标顺序推进管线，统计耗时并在全部完成后释放临时步骤链引用。
func _execute_from_index_async(start_index: int) -> Result:
	_state.phase = BootState.Phase.RUNNING
	_state.last_error = null
	var run_start_msec: int = Time.get_ticks_msec()

	for idx: int in range(start_index, _active_steps.size()):
		var step: BaseBootStep = _active_steps[idx]
		var step_id: StringName = step.get_step_id()
		_state.step_index = idx
		_state.current_step_id = step_id

		if _context.is_cancelled():
			return _finish_failed(step_id, Result.err_code(_ERR_CANCELLED, "Boot cancelled."))

		var step_start_msec: int = Time.get_ticks_msec()
		var step_res: Result = await step.execute_async(_context)
		var elapsed_ms: int = Time.get_ticks_msec() - step_start_msec
		_state.step_metrics_ms[String(step_id)] = elapsed_ms
		step_completed.emit(step_id, elapsed_ms, step_res)

		if step_res.is_err():
			if step.is_critical():
				_state.total_elapsed_ms += Time.get_ticks_msec() - run_start_msec
				return _finish_failed(step_id, step_res)
			_log(LogLevel.WARN, "Non-critical boot step '%s' failed: %s" % [String(step_id), step_res.error_message()])

	_state.total_elapsed_ms += Time.get_ticks_msec() - run_start_msec
	_state.phase = BootState.Phase.READY
	# 就绪后释放一次性执行步骤实例，避免进程常驻单例长期持有步骤对象
	_active_steps.clear()
	_last_result = Result.ok(_context)
	_log(LogLevel.INFO, "Boot pipeline ready in %d ms." % _state.total_elapsed_ms)
	boot_finished.emit(_last_result)
	return _last_result


## 记录关键步骤失败快照并向全部单飞等待方广播终止结果。
func _finish_failed(step_id: StringName, res: Result) -> Result:
	_state.phase = BootState.Phase.FAILED
	_state.last_error = res.error
	_last_result = res
	_log(LogLevel.ERROR, "Boot failed at step '%s': [%s] %s" % [String(step_id), res.error_code(), res.error_message()])
	boot_finished.emit(res)
	return res


## 按日志级别统一输出冷启日志，内核未就绪前自动降级至 RawLog。
func _log(level: int, msg: String) -> void:
	if App.logger == null:
		RawLog.write(level, _LOG_TAG, msg)
		return
	match level:
		LogLevel.ERROR:
			App.logger.error(_LOG_TAG, msg)
		LogLevel.WARN:
			App.logger.warn(_LOG_TAG, msg)
		_:
			App.logger.info(_LOG_TAG, msg)
#endregion
