extends Node

## 全局服务聚合根，负责强类型子系统门面聚合与单飞启动。[br]
##
## [b]核心职责：[/b][br]
## 1. [b]强类型门面聚合[/b]：统一持有 17 大核心子系统的抽象门面引用，供业务层通过 [code]App.<service>[/code] 访问；[br]
## 2. [b]单飞幂等启动[/b]：通过 [method bootstrap] 委托唯一组合根 [FrameworkRuntime] 完成依赖拓扑校验与显式注入装配；[br]
## 3. [b]OS 生命周期中枢[/b]：统一接管焦点切换、前后台挂起自动刷盘、物理返回键、低内存泄压与优雅退出协议。

## 当内核启动流程结束时触发。
signal bootstrap_completed(result: Result)

## ProjectSettings 中声明单场景独立运行冷启提供器脚本路径的配置键。
const STANDALONE_BOOT_SETTING_KEY: String = "application/boot/standalone_provider_path"
const _LOG_TAG: String = "App"
const _ERR_BOOT_FAILED: String = "Core.BootFailed"

#region Core Subsystems
var env:		RuntimeEnvironment		## 平台：运行环境只读事实快照
var logger:		BaseFrameworkLogger		## 核心契约：分级日志、染色输出与环形诊断缓冲
var clock:		ClockSystem				## 系统：防作弊单调时钟与服务端权威时间校准
var asset:		BaseAssetSystem			## 内容契约：同步缓存直通、并发加载合并与预算池
var input:		BaseInputSystem			## 设备契约：双轨映射、上下文栈与交互改键
var haptic:		HapticFeedback			## 设备：跨平台触觉反馈与双马达节流调度
var net:		BaseNetworkClient		## 平台契约：有界并发 HTTP 队列、退避重试与流式传输
var patch:		BasePatchSystem			## 内容契约：分包签名校验与资源包热挂载
var auth:		AuthSystem				## 平台：Steam 与设备指纹游客认证及网关换票
var storage:	BaseStorageSystem		## 平台契约：本地原子加密持久化与云盘同步
var locale:		LocalizationSystem		## 系统：开放标准区域代码切换与语种匹配
var shader:		ShaderSystem			## 媒体：着色器作用域注册、分帧预热与钉住租约
var scene:		SceneRouter				## 内容：顶层场景栈路由与无黑幕切场管线
var display:	DisplaySystem			## 设备：六层画布舞台、防越界窗口状态机与安全区投影
var cursor:		CursorSystem			## 设备：五层优先级光标裁决、高分屏缩放与窗口锁边
var audio:		AudioSystem				## 媒体：分组总线音量、背景音乐交叉淡变与音效池
var video:		VideoPlayer				## 媒体：离屏首帧门控视频播控与背景音乐正交避让
#endregion

#region Runtime State
var _runtime: FrameworkRuntime = null
var _boot_result: Result = null
var _progress_callbacks: Array[Callable] = []
var _boot_done: bool = false
var _booting: bool = false
var _is_quitting: bool = false
## 上层宿主与业务组合根注册的前置优雅停机钩子栈，退场时按后进先出逆序执行。
var _upper_shutdown_hooks: Array[Callable] = []
## 前后台与窗口失焦三级裁决状态机
var _lifecycle: AppLifecycleArbiter = AppLifecycleArbiter.new()
#endregion


#region Public Queries & Bootstrap API
## 当前 Framework 内核是否已完成初始化并处于就绪状态。
func is_bootstrapped() -> bool:
	return _boot_done


## 当前游戏逻辑是否经三级策略裁决处于暂停态。
func is_paused() -> bool:
	return _lifecycle.logic_paused


## 当前桌面窗口是否持有操作系统前台焦点。
func is_window_focused() -> bool:
	return _lifecycle.window_focused


## 当前应用是否处于后台态，包括 OS 挂起或窗口失焦。
func is_in_background() -> bool:
	return _lifecycle.in_background


## 当前音频流是否被操作系统挂起或强制暂停策略冻结。
func is_audio_frozen_by_lifecycle() -> bool:
	return _lifecycle.audio_frozen


## 查询当前生效的系统级失焦暂停策略模式。
func get_focus_pause_policy() -> FocusPausePolicy.Mode:
	return _lifecycle.get_effective_policy()


## 推入或更新指定来源的系统级失焦策略覆写，立即重新裁决当前运行态。
func set_focus_pause_policy(mode: FocusPausePolicy.Mode, source: StringName = &"gameplay") -> void:
	_apply_lifecycle_diff(_lifecycle.set_system_override(source, mode))


## 移除指定来源的系统级失焦策略覆写并回退至下层策略。
func clear_focus_pause_policy(source: StringName = &"gameplay") -> void:
	_apply_lifecycle_diff(_lifecycle.clear_system_override(source))


## 同步玩家设备本地的失焦自动暂停开关，仅在允许用户控制策略下生效。
func set_user_pause_on_focus_out(enabled: bool) -> void:
	_apply_lifecycle_diff(_lifecycle.set_user_pause_on_focus_out(enabled))


## 当前应用是否正在执行退出关闭流程。
func is_quitting() -> bool:
	return _is_quitting


## 注册上层宿主或业务组合根的前置优雅停机回调，在底座 17 服务停机前按逆序执行。
func register_upper_shutdown(callback: Callable) -> void:
	if callback.is_valid() and not _upper_shutdown_hooks.has(callback):
		_upper_shutdown_hooks.append(callback)


## 注销已登记的上层前置优雅停机回调。
func unregister_upper_shutdown(callback: Callable) -> void:
	_upper_shutdown_hooks.erase(callback)


## 获取当前 [FrameworkRuntime] 状态、模块启动耗时与前后台裁决诊断快照。
func get_runtime_diagnostics() -> Dictionary:
	if _runtime == null:
		return {"state": "UNINITIALIZED", "initialized": false, "lifecycle": _lifecycle.get_diagnostics()}
	var diag: Dictionary = _runtime.get_diagnostics()
	diag["lifecycle"] = _lifecycle.get_diagnostics()
	return diag


## 初始化 Framework 内核（单飞幂等：支持多调用方并发 `await`，共享同一次装配进度与结果）。[br]
## [param on_progress] 内核组件安装进度回调：[code]Callable(step_idx: int, total_steps: int, service_key: String)[/code]。
func bootstrap(on_progress: Callable = Callable()) -> Result:
	if _boot_done and _boot_result != null:
		if on_progress.is_valid():
			var total := RuntimeManifest.total_steps()
			on_progress.call(total, total, "ready")
		return _boot_result

	if on_progress.is_valid() and not _progress_callbacks.has(on_progress):
		_progress_callbacks.append(on_progress)

	if _booting:
		var wait_res: Result = await bootstrap_completed
		return wait_res if wait_res != null else Result.err_code(_ERR_BOOT_FAILED, "Framework bootstrap did not produce a result.")

	_booting = true
	_boot_result = null
	_runtime = FrameworkRuntime.new()
	_boot_result = await _runtime.initialize(self, _dispatch_boot_progress)
	_boot_done = _boot_result.is_ok()
	_booting = false
	_progress_callbacks.clear()

	if _boot_result.is_err():
		_log_error("Framework bootstrap failed: %s" % _boot_result.error_message())
		_runtime = null

	bootstrap_completed.emit(_boot_result)
	return _boot_result
#endregion


#region Engine Lifecycle & OS Notifications
func _ready() -> void:
	# 框架根节点与挂载其下的全部核心服务必须在 SceneTree.paused 期间持续运行
	process_mode = Node.PROCESS_MODE_ALWAYS
	# 禁用引擎收到关闭信号立即强退的默认行为，交由 _on_app_quit 执行异步落盘与逆序停机
	get_tree().set_auto_accept_quit(false)
	if EventBus != null and not EventBus.scene_changed.is_connected(_on_scene_changed):
		EventBus.scene_changed.connect(_on_scene_changed)
	# 延迟保底：若在编辑器中直接按 F6 独立运行非 BootstrapScene 场景，自动拉起内核并绑定当前场景
	_ensure_standalone_bootstrap.call_deferred()


func _exit_tree() -> void:
	if EventBus != null and EventBus.scene_changed.is_connected(_on_scene_changed):
		EventBus.scene_changed.disconnect(_on_scene_changed)
	_upper_shutdown_hooks.clear()
	_lifecycle.reset(get_tree())
	if _runtime != null:
		_runtime.dispose()
		_runtime = null
		_boot_done = false
		_boot_result = null


## 编辑器 F6 单场景独立运行保底：当主入口未抢占启动锁时自动拉起冷启提供器并绑定当前场景。
func _ensure_standalone_bootstrap() -> void:
	if _boot_done or _booting:
		return
	var current := get_tree().current_scene
	var res := await _run_standalone_boot_async()
	if res.is_ok() and scene != null and scene.is_empty() and is_instance_valid(current) and current is BaseScene:
		await scene.bind(current.scene_file_path, current as BaseScene)
		_sync_top_scene_policy()


## 优先通过配置的 BaseStandaloneBoot 提供器拉起完整冷启链，未配置时回退至纯框架内核启动。
func _run_standalone_boot_async() -> Result:
	var provider_path: String = str(ProjectSettings.get_setting(STANDALONE_BOOT_SETTING_KEY, "")).strip_edges()
	if not provider_path.is_empty() and ResourceLoader.exists(provider_path):
		var script_res: GDScript = ResourceLoader.load(provider_path) as GDScript
		if script_res != null:
			var instance: Object = script_res.new()
			if instance is BaseStandaloneBoot:
				return await (instance as BaseStandaloneBoot).run_standalone_async()
	return await bootstrap()


func _notification(what: int) -> void:
	match what:
		# 1. 移动端：应用切后台挂起与回前台恢复
		NOTIFICATION_APPLICATION_PAUSED:
			_on_app_paused()
		NOTIFICATION_APPLICATION_RESUMED:
			_on_app_resumed()

		# 2. 桌面端：应用级与窗口级焦点切出与切入
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_on_app_focus_out()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_on_app_focus_in()
		NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			# 内置子窗体如 OptionButton 下拉菜单弹出时会触发主窗口失焦，此时应用仍在前台，严禁误判后台静音
			if not _has_focused_app_window():
				_on_app_focus_out()
		NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_on_app_focus_in()

		# 3. 硬件交互：Android 物理返回键 / 侧滑返回
		NOTIFICATION_WM_GO_BACK_REQUEST:
			_on_app_go_back()

		# 4. 系统管控：窗口关闭请求与 OS 低内存警告
		NOTIFICATION_WM_CLOSE_REQUEST:
			_on_app_quit()
		NOTIFICATION_OS_MEMORY_WARNING:
			_on_app_low_memory()
#endregion


#region Internal Event Handlers
func _dispatch_boot_progress(step_idx: int, total_steps: int, service_key: String) -> void:
	for cb in _progress_callbacks.duplicate():
		if cb.is_valid():
			cb.call(step_idx, total_steps, service_key)


## 操作系统级应用挂起：最高优先级强制冻结逻辑树与音频。
func _on_app_paused() -> void:
	_log_info("OS application paused.")
	_sync_top_scene_policy(false)
	_apply_lifecycle_diff(_lifecycle.set_os_suspended(true))


## 操作系统级应用恢复：解除 OS 挂起态并按当前焦点与策略重新裁决。
func _on_app_resumed() -> void:
	_log_info("OS application resumed.")
	_sync_top_scene_policy(false)
	_apply_lifecycle_diff(_lifecycle.set_os_suspended(false))


## 桌面窗口失焦：始终广播焦点变化并按三级策略裁决逻辑暂停与音频冻结。
func _on_app_focus_out() -> void:
	if not _lifecycle.window_focused:
		return
	_log_info("Window focus out.")
	_sync_top_scene_policy(false)
	_apply_lifecycle_diff(_lifecycle.set_window_focused(false))


## 桌面窗口获焦：广播焦点恢复并解除由失焦触发的逻辑暂停与后台态。
func _on_app_focus_in() -> void:
	if _lifecycle.window_focused:
		return
	_log_info("Window focus in.")
	_sync_top_scene_policy(false)
	_apply_lifecycle_diff(_lifecycle.set_window_focused(true))


## 检测当前应用进程是否仍有任意原生窗口持有系统焦点，用于过滤子窗体弹窗假失焦。
func _has_focused_app_window() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	for win_id: int in DisplayServer.get_window_list():
		if DisplayServer.window_is_focused(win_id):
			return true
	return false


## 顶层场景切换完成时同步新场景声明的默认失焦暂停策略。
func _on_scene_changed(_path: String) -> void:
	_sync_top_scene_policy(true)


## 读取当前栈顶场景声明的失焦策略并同步至裁决状态机。
func _sync_top_scene_policy(apply_diff: bool = true) -> void:
	var mode: FocusPausePolicy.Mode = FocusPausePolicy.Mode.ALLOW_USER_CONTROL
	if scene != null:
		var top: BaseScene = scene.current()
		if is_instance_valid(top):
			mode = top._get_focus_pause_policy()
	var diff: Dictionary = _lifecycle.set_scene_policy(mode)
	if apply_diff:
		_apply_lifecycle_diff(diff)


## 按裁决差异字典顺序执行刷盘、焦点广播、音频冻结、逻辑树冻结与后台态通知。
func _apply_lifecycle_diff(diff: Dictionary) -> void:
	if bool(diff.get("entered_background", false)) and storage != null:
		storage.flush_async()
	if bool(diff.get("focus_changed", false)) and EventBus != null:
		EventBus.window_focus_changed.emit(bool(diff.get("window_focused", true)))
	if bool(diff.get("audio_freeze_changed", false)) and audio != null:
		audio.set_paused(bool(diff.get("audio_frozen", false)))
	if bool(diff.get("logic_pause_changed", false)):
		_lifecycle.sync_tree_pause(get_tree())
		var paused_now: bool = bool(diff.get("logic_paused", false))
		_log_info("App logic paused." if paused_now else "App logic resumed.")
		if EventBus != null:
			if paused_now:
				EventBus.app_paused.emit()
			else:
				EventBus.app_resumed.emit()
	if (bool(diff.get("background_changed", false)) or bool(diff.get("audio_freeze_changed", false))) and EventBus != null:
		EventBus.background_state_changed.emit(
			bool(diff.get("in_background", false)),
			bool(diff.get("audio_frozen", false))
		)


## 硬件返回请求：广播 [signal EventBus.app_back_pressed]。
func _on_app_go_back() -> void:
	_log_info("System back requested.")
	EventBus.app_back_pressed.emit()


## 优雅退出：先按逆序执行上层业务停机钩子，再执行底座逆序落盘停机协议并退出进程。
func _on_app_quit() -> void:
	if _is_quitting:
		return
	_is_quitting = true
	_log_info("Quit requested; running graceful shutdown...")
	await _run_upper_shutdown_async()
	if _runtime != null:
		await _runtime.shutdown_async()
		_runtime = null
		_boot_done = false
		_boot_result = null
	get_tree().quit()


## 按后进先出顺序执行全部已注册的上层前置停机回调并清空队列。
func _run_upper_shutdown_async() -> void:
	if _upper_shutdown_hooks.is_empty():
		return
	var hooks: Array[Callable] = _upper_shutdown_hooks.duplicate()
	_upper_shutdown_hooks.clear()
	for idx: int in range(hooks.size() - 1, -1, -1):
		var cb: Callable = hooks[idx]
		if cb.is_valid():
			await cb.call()


## 系统低内存警告：清理非钉住资源池与视频预热流缓存。
func _on_app_low_memory() -> void:
	_log_warn("OS low memory warning received; flushing non-pinned caches.")
	if asset != null:
		asset.purge_unpinned()
	if video != null:
		video.clear_cache()


func _log_info(msg: String) -> void:
	if logger != null:
		logger.info(_LOG_TAG, msg)
	else:
		RawLog.write(LogLevel.INFO, _LOG_TAG, msg)


func _log_warn(msg: String) -> void:
	if logger != null:
		logger.warn(_LOG_TAG, msg)
	else:
		RawLog.write(LogLevel.WARN, _LOG_TAG, msg)


func _log_error(msg: String) -> void:
	if logger != null:
		logger.error(_LOG_TAG, msg)
	else:
		RawLog.write(LogLevel.ERROR, _LOG_TAG, msg)
#endregion
