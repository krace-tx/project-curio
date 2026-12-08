class_name SceneTransitionType
extends RefCounted

## 场景流转过渡动画类型常量定义。
enum Type {
	AUTO = 0,        ## 智能匹配（Push 进场淡入，Pop 溶解揭开，2D Replace 景深缩放，含 3D 世界自动升级 CLEAN_PLATE）
	CROSS_PUSH = 1,  ## 进场淡入覆盖 (0.0 -> 1.0)
	CROSS_POP = 2,   ## 退场溶解揭开 (1.0 -> 0.0)
	DEPTH_ZOOM = 3,  ## 景深弹性缩放 (0.96x -> 1.0x)
	CLEAN_PLATE = 4, ## 视口末帧净底图快照柔和融切（通吃 2D UI 与 3D Node3D 舞台，零黑屏）
	NONE = 5,        ## 瞬切（调试/首屏移交/无动画）
}

const AUTO: int = Type.AUTO
const CROSS_PUSH: int = Type.CROSS_PUSH
const CROSS_POP: int = Type.CROSS_POP
const DEPTH_ZOOM: int = Type.DEPTH_ZOOM
const CLEAN_PLATE: int = Type.CLEAN_PLATE
const NONE: int = Type.NONE
