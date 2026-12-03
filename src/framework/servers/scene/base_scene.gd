class_name BaseScene
extends Node

## 顶层场景门面基类（Scene Root Base Class）。[br]
##
## [b]核心生命周期体系（6 阶段确定性编排）：[/b][br]
## - [b]Stage 1 前置退场（[method _on_prepare_exit]）[/b]：跳转刚发起、抓拍净底图或后台加载前触发，适宜收起浮层或提前停重型视频解码；[br]
## - [b]Stage 3 隐身装配（[method _on_enter]）[/b]：新场景在隐身状态下入树初始化，支持通过 [method report_enter_progress] 细分尾段进度；[br]
## - [b]Stage 4 揭幕首帧（[method _on_reveal]）[/b]：遮罩淡出或流式补间第 0 帧同步触发，适宜启动 UI 错峰入场与镜头推进演出；[br]
## - [b]Stage 5 休眠/销毁（[method _on_pause] / [method _on_resume] / [method _on_exit]）[/b]：栈压入休眠、弹出唤醒及最终销毁清理；[br]
## - [b]Stage 6 空闲稳态（[method _on_settled]）[/b]：转场彻底结束且撤除护盾后在可取消作用域内触发，适宜静默预热后续关卡资源。[br]
##
## 内置绑定场景生命周期的 [member task_scope]（[TaskScope]），在场景退栈或销毁时自动取消所有未完成悬挂任务。

#region Task Lifecycle Scope & Progress Sink
var _task_scope: TaskScope = null
var _enter_progress_sink: Callable = Callable()

## 当前场景绑定的异步任务作用域。场景退出或销毁时自动取消所有未完成任务。
var task_scope: TaskScope:
	get:
		if _task_scope == null or _task_scope.is_disposed():
			_task_scope = TaskScope.new(self, "Scene:%s" % get_class(), true)
		return _task_scope
#endregion


#region Engine Lifecycle & Task Control
func _enter_tree() -> void:
	if _task_scope == null or _task_scope.is_disposed():
		_task_scope = TaskScope.new(self, "Scene:%s" % get_class(), true)


func _exit_tree() -> void:
	_enter_progress_sink = Callable()
	if _task_scope != null:
		_task_scope.cancel_all("Scene exited tree.")


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task_scope != null:
		_task_scope.dispose("Scene freed.")


## 获取当前场景实例对应的 [code].tscn[/code] 资源路径。
func get_scene_path() -> String:
	if not scene_file_path.is_empty():
		return scene_file_path
	return resolve_scene_path(get_script() as Script)


## 根据脚本路径推导同名同目录的 [code].tscn[/code] 场景路径。
static func resolve_scene_path(scene_script: Script) -> String:
	if scene_script == null:
		return ""
	var script_path: String = scene_script.resource_path
	if script_path.is_empty():
		return ""
	return script_path.get_basename() + ".tscn"


## 主动取消当前场景作用域下的所有异步任务（由场景管线在退栈时或业务层按需调用）。
func cancel_tasks(reason: String = "Scene tasks cancelled.") -> void:
	if _task_scope != null:
		_task_scope.cancel_all(reason)


## 由场景加载管线在执行 [method _on_enter] 前后绑定/解绑尾段子进度回调（外部业务无需调用）。
func set_enter_progress_sink(sink: Callable) -> void:
	_enter_progress_sink = sink


## 在重写异步 [method _on_enter]（如分帧程序化生成地图）期间，按需向加载遮罩上报当前装配子进度（[code]0.0 ~ 1.0[/code]）。
func report_enter_progress(sub_ratio: float, hint_key: StringName = &"") -> void:
	if _enter_progress_sink.is_valid():
		_enter_progress_sink.call(clampf(sub_ratio, 0.0, 1.0), hint_key)
#endregion


#region Declarative Asset & Shader Manifest Hooks
## 声明当前场景进场前需并发预加载并纳入栈帧 [code]Pin[/code] 租约保活的动态资源路径列表（在实例化后、入树前调用）。[br]
## [param _params] 本次跳转传入的强类型参数（可据此按关卡 ID 动态拼装怪物/音效预载表）。
func _get_preload_assets(_params: BaseParams = null) -> Array[String]:
	return []


## 声明当前场景进场前需通过 [BaseShaderSystem] 激活的着色器作用域标识列表，出栈销毁时自动释放租约。
func _get_shader_scopes(_params: BaseParams = null) -> Array[StringName]:
	return []


## 声明当前场景进场前需临时分帧烘烤的材质、着色器或特效预制体路径列表，由 [BaseShaderSystem] 托管并在退场时释放。
func _get_warmup_shaders(_params: BaseParams = null) -> Array[String]:
	return []


## 声明当前场景在桌面窗口失焦时的系统级暂停策略，默认允许由玩家本地设置控制。
func _get_focus_pause_policy() -> FocusPausePolicy.Mode:
	return FocusPausePolicy.Mode.ALLOW_USER_CONTROL
#endregion


#region Scene Lifecycle Hooks
## [Stage 1] 前置退场准备：导航刚发起、截屏抓拍或后台加载新场景前触发（支持同步或 [code]await[/code] 异步重写）。
func _on_prepare_exit(_ctx: SceneTransitionContext) -> void:
	pass


## [Stage 3] 隐身进场装配：新实例在隐身保护态下入树时调用（异步等待期间不会发生未转场画面裸露闪烁）。
func _on_enter(_params: BaseParams = null) -> void:
	pass


## [Stage 4] 揭幕首帧信号：外层过渡补间或加载遮罩开始揭幕的第 0 帧同步调用，用于启动界面错峰入场编排。
func _on_reveal() -> void:
	pass


## [Stage 5] 最终退出：场景从栈中移除并即将销毁前调用。
func _on_exit() -> void:
	pass


## [Stage 5] 暂停挂起：被新场景 Push 压入栈底，或处于栈顶激活态时应用切入后台时调用。
func _on_pause() -> void:
	pass


## [Stage 5] 唤醒恢复：上层场景 Pop 离开重回栈顶，或处于栈顶激活态时应用切回前台时调用。
func _on_resume(_params: BaseParams = null) -> void:
	pass


## [Stage 6] 转场后平稳空闲窗：动画彻底结束、护盾撤除后在可取消作用域中调用（新导航发起时 [param _token] 立即取消）。
func _on_settled(_ctx: SceneTransitionContext, _token: CancellationToken) -> void:
	pass
#endregion
