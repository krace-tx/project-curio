class_name SceneLoadOrder
extends RefCounted

## 场景切换期间「旧场景卸载」与「新场景加载」的先后顺序策略枚举。[br]
##
## 用于在「丝滑连续画面（保留旧场）」与「单倍显存削峰（先卸旧场）」之间按场景体量精确调度。
enum Order {
	AUTO = 0,                  ## 智能推导：默认采用隐身先载后卸；若旧场景包含 3D 世界则自动采用净底图先卸后载削峰
	STAGED_LOAD_FIRST = 1,     ## 隐身先载后卸：保留旧场画面垫底，后台预载并隐身就绪新场后再揭幕并销毁旧场
	UNLOAD_FIRST_SNAPSHOT = 2, ## 净底图先卸后载：0ms 抓拍视口末帧净底图托底，立即销毁旧场释放内存后再加载新场
}

const AUTO: int = Order.AUTO
const STAGED_LOAD_FIRST: int = Order.STAGED_LOAD_FIRST
const UNLOAD_FIRST_SNAPSHOT: int = Order.UNLOAD_FIRST_SNAPSHOT
