class_name CrossDomainWiring
extends RefCounted

## 跨服务与宿主横切事件集中联线器。
##
## 定位：归属 src/game/composition，集中收口宿主 UI、业务路由器与全局业务服务之间的跨模块事件联动，保持各业务服务零横切互引。
## 核心流程：attach 绑定系统返回键裁决与跨服务领域事件 -> 运行期按固定优先级转发 -> dispose 对称拆线确保零信号泄漏。
## 依赖边界：仅在顶层装配层组合 UIHost、GameRouter 与 EventBus。

#region Private State
## 宿主通用界面管理器引用。
var _ui_host: UIHost = null
## 游戏业务路由器引用。
var _router: GameRouter = null
## 当前是否已向 EventBus 挂载系统级信号连接。
var _attached: bool = false
## 已登记的动态领域事件订阅条目列表，用于退场对称解绑。
var _domain_bindings: Array[Dictionary] = []
#endregion


#region Lifecycle & Wiring
## 绑定宿主界面与业务路由器，接通系统物理返回键优先级裁决链。
func attach(ui_host: UIHost, router: GameRouter) -> void:
	dispose()
	_ui_host = ui_host
	_router = router
	if EventBus != null and not EventBus.app_back_pressed.is_connected(_on_app_back_pressed):
		EventBus.app_back_pressed.connect(_on_app_back_pressed)
	_attached = true


## 集中登记一条跨服务动态领域事件联动，退场时自动由本联线器统一调用 EventBus.off 拆除。
func bind_domain_event(event_name: StringName, callback: Callable) -> void:
	if event_name.is_empty() or not callback.is_valid() or EventBus == null:
		return
	EventBus.on(event_name, callback)
	_domain_bindings.append({
		"event_name": event_name,
		"callback": callback,
	})


## 对称断开全部系统信号与动态领域事件订阅，清空外部实例引用。
func dispose() -> void:
	if EventBus != null:
		if EventBus.app_back_pressed.is_connected(_on_app_back_pressed):
			EventBus.app_back_pressed.disconnect(_on_app_back_pressed)
		for idx: int in range(_domain_bindings.size() - 1, -1, -1):
			var item: Dictionary = _domain_bindings[idx]
			var ev_name: StringName = item.get("event_name", &"") as StringName
			var cb: Callable = item.get("callback", Callable()) as Callable
			if not ev_name.is_empty() and cb.is_valid():
				EventBus.off(ev_name, cb)
	_domain_bindings.clear()
	_ui_host = null
	_router = null
	_attached = false


## 判断当前跨模块联线是否处于激活态。
func is_attached() -> bool:
	return _attached
#endregion


#region Cross-Service Event Handlers
## 系统返回键裁决：优先关闭栈顶允许返回的模态弹窗，无活跃弹窗时委托业务路由器退栈。
func _on_app_back_pressed() -> void:
	if _ui_host != null and _ui_host.has_open_modal():
		_ui_host.pop_top_modal(false)
		return
	if _router != null:
		_router.handle_back_request_async()
#endregion
