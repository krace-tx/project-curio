class_name UIHost
extends RefCounted

## 宿主级通用界面调度器，统一托管模态弹窗栈与全局提示画布层。
##
## 定位：归属 src/game/ui，复用 DisplaySystem 的 POPUP 与 TOAST 画布层，管理模态栈生命周期与 UI 输入上下文门控。
## 核心流程：open_modal 挂载弹窗并自动压入 UI 输入上下文 -> 监听 dismiss_requested 或返回键出栈销毁 -> 栈空自动弹出 UI 输入上下文。
## 依赖边界：仅依赖 BaseModalView、DisplaySystem、BaseInputSystem、InputContextType、BaseFrameworkLogger、BaseParams 与 Result，零具体游戏耦合。

#region Constants
## 界面宿主日志标签。
const _LOG_TAG: String = "UIHost"
## 传入弹窗实例无效错误码。
const ERR_INVALID_MODAL: String = "UI.InvalidModal"
## 显示系统画布层尚未就绪错误码。
const ERR_LAYER_UNAVAILABLE: String = "UI.LayerUnavailable"
#endregion

#region Private State
## 显示画布分层系统引用。
var _display: DisplaySystem = null
## 输入上下文门控系统引用。
var _input: BaseInputSystem = null
## 框架分级日志引用。
var _logger: BaseFrameworkLogger = null
## 当前活跃的模态弹窗栈，栈顶位于数组末尾。
var _modal_stack: Array[BaseModalView] = []
## 每个已入栈弹窗实例对应的关闭信号回调映射表，键为实例整数 ID。
var _dismiss_bindings: Dictionary = {}
## 标记当前是否已由本宿主向输入系统压入了 UI 上下文。
var _ui_context_pushed: bool = false
#endregion


#region Lifecycle
## 显式注入显示系统、输入系统与日志门面。
func _init(
	display: DisplaySystem,
	input: BaseInputSystem = null,
	logger: BaseFrameworkLogger = null
) -> void:
	_display = display
	_input = input
	_logger = logger


## 逆序关闭并销毁全部活跃模态弹窗，恢复输入上下文并释放底层引用。
func dispose() -> void:
	clear_modals()
	_sync_input_context()
	_display = null
	_input = null
	_logger = null
#endregion


#region Modal Stack Operations
## 将模态弹窗挂载至 POPUP 画布层并压入栈顶，同时同步激活 UI 输入上下文。
func open_modal(modal: BaseModalView, params: BaseParams = null) -> Result:
	if modal == null or not is_instance_valid(modal):
		return Result.err_code(ERR_INVALID_MODAL, "Modal instance is null or freed.")
	var popup_layer: CanvasLayer = get_popup_layer()
	if popup_layer == null:
		modal.queue_free()
		return Result.err_code(ERR_LAYER_UNAVAILABLE, "DisplaySystem POPUP layer is unavailable.")

	if not _modal_stack.is_empty():
		var prev_top: BaseModalView = _modal_stack[_modal_stack.size() - 1]
		if is_instance_valid(prev_top):
			prev_top.process_mode = Node.PROCESS_MODE_DISABLED

	if modal.get_parent() == null:
		popup_layer.add_child(modal)
	modal.process_mode = Node.PROCESS_MODE_INHERIT
	_modal_stack.append(modal)
	_bind_modal_dismiss(modal)
	_sync_input_context()
	modal._on_modal_open(params)
	return Result.ok(modal)


## 尝试弹出并销毁当前栈顶模态弹窗，force 为假时遵守弹窗的 close_on_back 开关。
func pop_top_modal(force: bool = false) -> bool:
	_prune_invalid_modals()
	if _modal_stack.is_empty():
		_sync_input_context()
		return false
	var top: BaseModalView = _modal_stack[_modal_stack.size() - 1]
	if not force and not top.close_on_back:
		return false
	return close_modal(top)


## 关闭并销毁指定的已入栈模态弹窗，自动唤醒新栈顶并更新输入门控。
func close_modal(modal: BaseModalView) -> bool:
	_prune_invalid_modals()
	var idx: int = _modal_stack.find(modal)
	if idx < 0:
		return false
	_modal_stack.remove_at(idx)
	_teardown_modal(modal)

	if not _modal_stack.is_empty():
		var next_top: BaseModalView = _modal_stack[_modal_stack.size() - 1]
		if is_instance_valid(next_top):
			next_top.process_mode = Node.PROCESS_MODE_INHERIT
	_sync_input_context()
	return true


## 立即逆序清空并销毁栈内全部模态弹窗。
func clear_modals() -> void:
	for idx: int in range(_modal_stack.size() - 1, -1, -1):
		var modal: BaseModalView = _modal_stack[idx]
		_teardown_modal(modal)
	_modal_stack.clear()
	_dismiss_bindings.clear()
	_sync_input_context()
#endregion


#region Queries & Canvas Access
## 判断当前是否存在至少一个打开状态的模态弹窗。
func has_open_modal() -> bool:
	_prune_invalid_modals()
	return not _modal_stack.is_empty()


## 返回当前活跃模态弹窗栈深度。
func modal_count() -> int:
	_prune_invalid_modals()
	return _modal_stack.size()


## 获取 DisplaySystem 托管的模态弹窗 CanvasLayer 容器。
func get_popup_layer() -> CanvasLayer:
	if _display == null or not is_instance_valid(_display):
		return null
	return _display.get_layer(DisplaySystem.Layer.POPUP)


## 获取 DisplaySystem 托管的全局轻量提示 CanvasLayer 容器。
func get_toast_layer() -> CanvasLayer:
	if _display == null or not is_instance_valid(_display):
		return null
	return _display.get_layer(DisplaySystem.Layer.TOAST)
#endregion


#region Internal Helpers
## 为入栈弹窗成对绑定关闭请求信号。
func _bind_modal_dismiss(modal: BaseModalView) -> void:
	var inst_id: int = modal.get_instance_id()
	var handler := func(_reason: StringName) -> void:
		close_modal(modal)
	_dismiss_bindings[inst_id] = handler
	if not modal.dismiss_requested.is_connected(handler):
		modal.dismiss_requested.connect(handler)


## 解绑信号、触发退场钩子并安全释放单个弹窗节点。
func _teardown_modal(modal: BaseModalView) -> void:
	if modal == null or not is_instance_valid(modal):
		return
	var inst_id: int = modal.get_instance_id()
	if _dismiss_bindings.has(inst_id):
		var handler: Callable = _dismiss_bindings[inst_id] as Callable
		_dismiss_bindings.erase(inst_id)
		if handler.is_valid() and modal.dismiss_requested.is_connected(handler):
			modal.dismiss_requested.disconnect(handler)
	modal._on_modal_close()
	modal.queue_free()


## 剔除外部意外提前销毁的失效节点引用。
func _prune_invalid_modals() -> void:
	for idx: int in range(_modal_stack.size() - 1, -1, -1):
		if not is_instance_valid(_modal_stack[idx]):
			_modal_stack.remove_at(idx)


## 根据当前模态栈是否非空，成对压入或弹出 UI 输入上下文阻断底层玩法输入。
func _sync_input_context() -> void:
	if _input == null or not is_instance_valid(_input):
		_ui_context_pushed = false
		return
	var should_push: bool = not _modal_stack.is_empty()
	if should_push and not _ui_context_pushed:
		_input.push_context(InputContextType.Context.UI)
		_ui_context_pushed = true
	elif not should_push and _ui_context_pushed:
		_input.pop_context(InputContextType.Context.UI)
		_ui_context_pushed = false
#endregion
