class_name BaseModalView
extends Control

## 宿主级通用模态弹窗视图基类。
##
## 定位：归属 src/game/ui，作为挂载在 DisplaySystem.Layer.POPUP 画布层上的模态弹窗统一生命周期基类。
## 核心流程：由 UIHost 压栈挂载并调用 _on_modal_open -> 响应交互或物理返回键触发 request_dismiss -> 出栈执行 _on_modal_close 并释放任务作用域。
## 依赖边界：仅依赖 BaseParams、TaskScope 与 Godot Control，零具体游戏业务耦合。

#region Signals
## 弹窗请求关闭并出栈时发出。
signal dismiss_requested(reason: StringName)
#endregion

#region Exports & Private State
## 是否允许系统返回键或 ESC 快捷键自动关闭本弹窗。
@export var close_on_back: bool = true

## 绑定本弹窗存活周期的异步任务作用域。
var _task_scope: TaskScope = null

## 获取当前弹窗关联的异步任务作用域，退树或销毁时自动取消悬挂协程。
var task_scope: TaskScope:
	get:
		if _task_scope == null or _task_scope.is_disposed():
			_task_scope = TaskScope.new(self, "Modal:%s" % get_class(), true)
		return _task_scope
#endregion


#region Engine Lifecycle
## 入树时确保异步任务作用域可用。
func _enter_tree() -> void:
	if _task_scope == null or _task_scope.is_disposed():
		_task_scope = TaskScope.new(self, "Modal:%s" % get_class(), true)


## 退树时立即取消本弹窗内未完成的异步任务。
func _exit_tree() -> void:
	if _task_scope != null:
		_task_scope.cancel_all("Modal exited tree.")


## 节点销毁前彻底释放任务作用域引用。
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task_scope != null:
		_task_scope.dispose("Modal freed.")
#endregion


#region Public Control & Virtual Hooks
## 向宿主 UIHost 发起关闭当前弹窗请求。
func request_dismiss(reason: StringName = &"user") -> void:
	dismiss_requested.emit(reason)


## 弹窗挂载至 POPUP 画布层后由 UIHost 调用的进场初始化钩子。
func _on_modal_open(_params: BaseParams = null) -> void:
	pass


## 弹窗从模态栈移除并销毁前由 UIHost 调用的清理钩子。
func _on_modal_close() -> void:
	pass
#endregion
