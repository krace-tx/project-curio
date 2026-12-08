class_name SceneTransitionContext
extends BaseParams

## 场景转场只读上下文快照（继承自 [BaseParams]）。[br]
##
## 在转场前置钩子（[method BaseScene._on_prepare_exit]）、瞬态加载遮罩（[method BaseSceneLoadingOverlay.open_overlay]）
## 以及转场后稳定窗口钩子（[method BaseScene._on_settled]）之间传递，消除业务侧硬编码路径猜测。

## 本次路由操作动词（[code]&"replace"[/code] / [code]&"push"[/code] / [code]&"pop"[/code] / [code]&"bind"[/code]）。
var op: StringName = &"replace"

## 迁出源场景资源路径（首屏首次进入时为空字符串）。
var from_path: String = ""

## 迁入目标场景资源路径。
var to_path: String = ""

## 本次转场实际生效的加载/卸载顺序策略（见 [SceneLoadOrder]）。
var load_order: int = SceneLoadOrder.STAGED_LOAD_FIRST

## 本次转场实际生效的内存回收策略（见 [SceneMemoryPolicy]）。
var memory_policy: int = SceneMemoryPolicy.KEEP_WARM

## 本次转场请求的视觉动效类型（见 [SceneTransitionType]）。
var transition_type: int = SceneTransitionType.AUTO


func _init(
	p_op: StringName = &"replace",
	p_from_path: String = "",
	p_to_path: String = "",
	p_load_order: int = SceneLoadOrder.STAGED_LOAD_FIRST,
	p_memory_policy: int = SceneMemoryPolicy.KEEP_WARM,
	p_transition_type: int = SceneTransitionType.AUTO
) -> void:
	op = p_op
	from_path = p_from_path
	to_path = p_to_path
	load_order = p_load_order
	memory_policy = p_memory_policy
	transition_type = p_transition_type
