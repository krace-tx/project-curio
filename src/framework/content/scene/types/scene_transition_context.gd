class_name SceneTransitionContext
extends BaseParams

## 场景转场只读上下文快照。
##
## 定位：归属 framework/content/scene/types，在场景退出预备钩子、瞬态加载遮罩与落定稳定窗口钩子之间传递路由事实。
## 核心流程：由 ScenePipeline 在转场起点构造 -> 依次传递给旧场景、遮罩与新场景。
## 依赖边界：继承 BaseParams，仅引用 SceneNavOptions 与 SceneTransitionType。

## 本次路由操作动词。
var op: StringName = &"replace"
## 迁出源场景资源路径。
var from_path: String = ""
## 迁入目标场景资源路径。
var to_path: String = ""
## 本次转场实际生效的加载卸载顺序策略。
var load_order: int = SceneNavOptions.LoadOrder.STAGED_LOAD_FIRST
## 本次转场实际生效的内存回收策略。
var memory_policy: int = SceneNavOptions.MemoryPolicy.KEEP_WARM
## 本次转场请求的视觉动效类型。
var transition_type: int = SceneTransitionType.AUTO


func _init(
	p_op: StringName = &"replace",
	p_from_path: String = "",
	p_to_path: String = "",
	p_load_order: int = SceneNavOptions.LoadOrder.STAGED_LOAD_FIRST,
	p_memory_policy: int = SceneNavOptions.MemoryPolicy.KEEP_WARM,
	p_transition_type: int = SceneTransitionType.AUTO
) -> void:
	op = p_op
	from_path = p_from_path
	to_path = p_to_path
	load_order = p_load_order
	memory_policy = p_memory_policy
	transition_type = p_transition_type
