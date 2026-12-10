class_name BootScene
extends BaseScene

## 冷启动主入口场景装配壳。
##
## 定位：零业务资产依赖的极薄启动场景，首帧驱动 BootPipeline 执行冷启装配并移交首个业务场景。
## 核心流程：_ready 发起冷启 -> 绑定 SceneRouter -> 成功移交首屏或停留模板就绪态 -> 失败展示兜底重试面板。
## 依赖边界：归属 src/game/bootstrap，仅依赖 BootPipeline、BootConfig、BootContext 与框架门面 App。

#region Constants & Exports
## 启动入口场景日志标签。
const _LOG_TAG: String = "BootScene"

## 可选检视器覆写的冷启动本体配置，留空时读取默认 boot_config.tres。
@export var boot_config: BootConfig = null
#endregion


#region Node References & Private State
## 冷启动关键故障兜底面板容器。
@onready var _error_panel: PanelContainer = %ErrorPanel

## 故障错误码与错误描述展示文本。
@onready var _error_detail_label: Label = %ErrorDetailLabel

## 故障兜底重试触发按钮。
@onready var _retry_button: Button = %RetryButton

## 故障兜底优雅退出按钮。
@onready var _quit_button: Button = %QuitButton

## 当前是否正在执行冷启动或重试流程，防止按钮重入。
var _is_busy: bool = false
#endregion


#region BaseScene Lifecycle
## 冷启动期间保持后台持续推进，避免切窗导致启动停滞。
func _get_focus_pause_policy() -> FocusPausePolicy.Mode:
	return FocusPausePolicy.Mode.FORCE_KEEP_RUNNING


## 绑定兜底按钮信号并在首帧抢占 App.bootstrap 单飞锁发起冷启动。
func _ready() -> void:
	_error_panel.visible = false
	_retry_button.pressed.connect(_on_retry_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	_run_boot_async()


## 退树时成对解绑按钮信号并交给基类取消未完成协程作用域。
func _exit_tree() -> void:
	super._exit_tree()
	if is_instance_valid(_retry_button) and _retry_button.pressed.is_connected(_on_retry_pressed):
		_retry_button.pressed.disconnect(_on_retry_pressed)
	if is_instance_valid(_quit_button) and _quit_button.pressed.is_connected(_on_quit_pressed):
		_quit_button.pressed.disconnect(_on_quit_pressed)
#endregion


#region Boot Execution Flow
## 启动首次冷启装配流水线并在节点存活时交由结果分发器处理。
func _run_boot_async() -> void:
	if _is_busy:
		return
	_set_busy(true)
	var res: Result = await BootPipeline.shared().run_async(boot_config, task_scope.get_token())
	if _is_alive_in_tree():
		await _handle_boot_result_async(res)


## 从上次失败步骤发起断点重试并在节点存活时交由结果分发器处理。
func _retry_boot_async() -> void:
	if _is_busy:
		return
	_set_busy(true)
	var res: Result = await BootPipeline.shared().retry_async(task_scope.get_token())
	if _is_alive_in_tree():
		await _handle_boot_result_async(res)


## 根据冷启动结果分流至故障展示、模板就绪态或首屏切换流程。
func _handle_boot_result_async(res: Result) -> void:
	if res.is_err():
		_show_error(res.error_code(), res.error_message())
		_set_busy(false)
		return

	if not await _bind_to_scene_router_if_main_async():
		return

	var ctx: BootContext = BootPipeline.shared().context
	var entry_path: String = ctx.resolve_entry_scene_path()
	if entry_path.is_empty():
		_enter_template_ready_state()
		_set_busy(false)
		return

	await _transition_to_entry_scene_async(ctx, entry_path)


## 仅当本节点为当前顶层主场景且路由栈为空时绑定至 App.scene，返回绑定后节点是否仍存活。
func _bind_to_scene_router_if_main_async() -> bool:
	if App.scene != null and App.scene.is_empty() and get_tree().current_scene == self:
		await App.scene.bind(get_scene_path(), self)
	return _is_alive_in_tree()


## 执行向声明首屏场景的顶层路由切换，失败时展示兜底重试界面。
func _transition_to_entry_scene_async(ctx: BootContext, entry_path: String) -> void:
	var nav_res: Result = await App.scene.replace(entry_path, ctx.entry_params, ctx.resolve_entry_transition())
	if not _is_alive_in_tree():
		return
	if nav_res.is_err():
		_show_error(nav_res.error_code(), nav_res.error_message())
		_set_busy(false)


## 未配置首屏入口时自动确认看门狗健康态并输出结构化诊断日志。
func _enter_template_ready_state() -> void:
	BootPipeline.shared().confirm_boot_healthy()
	if App.logger != null:
		App.logger.info(_LOG_TAG, "Template boot ready without entry scene: %s" % JSON.stringify(
			BootPipeline.shared().get_diagnostics()
		))


## 校验当前场景实例在异步唤醒后仍有效且位于场景树内。
func _is_alive_in_tree() -> bool:
	return is_instance_valid(self) and is_inside_tree()
#endregion


#region Fallback UI & Signal Handlers
## 切换忙态标记并同步禁用重试按钮及收起旧错误卡片。
func _set_busy(busy: bool) -> void:
	_is_busy = busy
	if busy:
		_error_panel.visible = false
	_retry_button.disabled = busy


## 填充错误码与描述文本并展开居中兜底故障面板。
func _show_error(code: String, message: String) -> void:
	_error_detail_label.text = "[%s] %s" % [code, message]
	_error_panel.visible = true


## 响应重试按钮点击，重新推进失败的冷启或切场步骤。
func _on_retry_pressed() -> void:
	_retry_boot_async()


## 响应退出按钮点击，通过窗口关闭通知走 App 优雅停机协议。
func _on_quit_pressed() -> void:
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
#endregion
