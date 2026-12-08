class_name SceneNavOptions
extends RefCounted

## 场景路由导航调度配置与策略枚举集合。
##
## 定位：归属 framework/content/scene/types，集中定义加载卸载顺序、分级内存回收策略、进度阶段枚举与瞬态加载遮罩选项。
## 核心流程：通过语义工厂构造策略实例 -> 传入 SceneRouter 导航接口驱动 ScenePipeline 与 SceneOverlayDriver。
## 依赖边界：仅引用 BaseSceneLoadingOverlay 与 BaseParams。

#region Strategy & Phase Enums
## 新旧场景的加载与卸载先后顺序策略枚举。
enum LoadOrder {
	AUTO = 0,
	STAGED_LOAD_FIRST = 1,
	UNLOAD_FIRST_SNAPSHOT = 2,
}

## 转场期间与落定后的资产缓存回收策略枚举。
enum MemoryPolicy {
	KEEP_WARM = 0,
	TRIM_AFTER_TRANSITION = 1,
	PURGE_UNDER_SHIELD = 2,
}

## 场景加载管线内部真实进度阶段枚举。
enum LoadPhase {
	SCENE_LOAD = 0,
	ASSET_PRELOAD = 1,
	SCENE_ENTER = 2,
	READY = 3,
}

## 默认加载遮罩防闪烁延迟阈值秒数。
const DEFAULT_OVERLAY_DELAY_SEC: float = 0.20
## 遮罩显影后的最短驻留秒数。
const DEFAULT_OVERLAY_MIN_DWELL_SEC: float = 0.30
## 重型舞台快速返回轻量界面时的默认融切秒数。
const DEFAULT_FAST_DISSOLVE_SEC: float = 0.14
#endregion

#region Configuration Fields
## 新旧场景的加载与卸载先后顺序策略。
var load_order: int = LoadOrder.AUTO
## 转场期间及落定后的资产缓存回收策略。
var memory_policy: int = MemoryPolicy.KEEP_WARM
## 本次转场补间或融切时长覆盖秒数，负数表示沿用默认时长。
var duration_override: float = -1.0
## 按需传入的瞬态加载遮罩节点实例。
var loading_overlay: BaseSceneLoadingOverlay = null
## 按需传入的瞬态加载遮罩预制体路径。
var loading_overlay_path: String = ""
## 透传给瞬态加载遮罩的强类型参数。
var loading_params: BaseParams = null
## 瞬态加载遮罩延迟显影阈值秒数。
var overlay_delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC
## 瞬态加载遮罩显影后的最短驻留秒数。
var overlay_min_dwell_sec: float = DEFAULT_OVERLAY_MIN_DWELL_SEC
## 可选的外部进度监听回调。
var on_progress: Callable = Callable()
#endregion


#region Semantic Preset Factories & Helpers
## 将加载阶段枚举值转换为语义化标识。
static func phase_to_key(phase: int) -> StringName:
	match phase:
		LoadPhase.SCENE_LOAD:
			return &"scene_load"
		LoadPhase.ASSET_PRELOAD:
			return &"asset_preload"
		LoadPhase.SCENE_ENTER:
			return &"scene_enter"
		LoadPhase.READY:
			return &"ready"
		_:
			return &"unknown"


## 构造标准默认导航选项。
static func default_options() -> SceneNavOptions:
	return SceneNavOptions.new()


## 构造进入重型舞台的隐身先载后卸与延迟遮罩预设。
static func heavy_stage(
	overlay_or_path: Variant = null,
	overlay_params: BaseParams = null,
	delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC
) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = LoadOrder.STAGED_LOAD_FIRST
	opts.memory_policy = MemoryPolicy.KEEP_WARM
	opts.overlay_delay_sec = delay_sec
	opts.loading_params = overlay_params
	_assign_overlay_target(opts, overlay_or_path)
	return opts


## 构造退出重型关卡返回轻量界面的净底图先卸后载预设。
static func fast_return(dissolve_sec: float = DEFAULT_FAST_DISSOLVE_SEC) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = LoadOrder.UNLOAD_FIRST_SNAPSHOT
	opts.memory_policy = MemoryPolicy.TRIM_AFTER_TRANSITION
	opts.duration_override = dissolve_sec
	return opts


## 构造跨重型大关卡切换时的遮蔽期深度清仓预设。
static func clean_slate(
	overlay_or_path: Variant = null,
	overlay_params: BaseParams = null,
	delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC
) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = LoadOrder.UNLOAD_FIRST_SNAPSHOT
	opts.memory_policy = MemoryPolicy.PURGE_UNDER_SHIELD
	opts.overlay_delay_sec = delay_sec
	opts.loading_params = overlay_params
	_assign_overlay_target(opts, overlay_or_path)
	return opts


static func _assign_overlay_target(opts: SceneNavOptions, overlay_or_path: Variant) -> void:
	if overlay_or_path is BaseSceneLoadingOverlay:
		opts.loading_overlay = overlay_or_path as BaseSceneLoadingOverlay
	elif overlay_or_path is String:
		opts.loading_overlay_path = overlay_or_path as String
#endregion
