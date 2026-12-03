class_name SceneNavOptions
extends RefCounted

## 场景路由导航高级调度配置选项（Scene Navigation Options）。[br]
##
## 组合「加载/卸载顺序（[SceneLoadOrder]）」、「分级内存治理（[SceneMemoryPolicy]）」与
## 「按需瞬态加载遮罩（[BaseSceneLoadingOverlay]）」三大正交维度，驱动单一 6 阶段转场管线。

#region Constants
## 默认加载遮罩防闪烁延迟阈值（秒）：若目标在 200ms 内完成就绪则静默走流式转场，不弹出进度条。
const DEFAULT_OVERLAY_DELAY_SEC: float = 0.20

## 遮罩一旦跨过延迟阈值显影后的最短驻留时长（秒）：杜绝“刚闪出 1 帧就加载完消失”的视觉抽搐。
const DEFAULT_OVERLAY_MIN_DWELL_SEC: float = 0.30

## 重型舞台快速返回轻量界面时的默认净底图融切时长（秒）。
const DEFAULT_FAST_DISSOLVE_SEC: float = 0.14
#endregion

#region Configuration Fields
## 新旧场景的加载与卸载先后顺序策略（默认 [constant SceneLoadOrder.AUTO]）。
var load_order: int = SceneLoadOrder.AUTO

## 转场期间及落定后的资产缓存回收策略（默认 [constant SceneMemoryPolicy.KEEP_WARM]）。
var memory_policy: int = SceneMemoryPolicy.KEEP_WARM

## 本次转场补间/融切时长覆盖值（秒）；负数表示沿用过渡器标准默认时长（0.22s）。
var duration_override: float = -1.0

## 按需传入的瞬态加载遮罩节点实例（由管线自动挂载并在转场结束后自动 [code]queue_free()[/code]）。
var loading_overlay: BaseSceneLoadingOverlay = null

## 按需传入的瞬态加载遮罩 [code].tscn[/code] 预制体路径，由场景管线自动加载、挂载并在切换完成后释放。
var loading_overlay_path: String = ""

## 透传给瞬态加载遮罩 [method BaseSceneLoadingOverlay.open_overlay] 的强类型参数（可选）。
var loading_params: BaseParams = null

## 瞬态加载遮罩延迟显影阈值（秒）；设为 [code]<= 0.0[/code] 表示第 0 帧立即展示遮罩。
var overlay_delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC

## 瞬态加载遮罩显影后的最短驻留时长（秒）。
var overlay_min_dwell_sec: float = DEFAULT_OVERLAY_MIN_DWELL_SEC

## 可选的外部进度监听回调，支持 [code]func(ratio)[/code]、[code]func(ratio, phase)[/code] 或 [code]func(ratio, phase, hint_key)[/code]。
var on_progress: Callable = Callable()
#endregion

#region Semantic Preset Factories
## 构造标准默认配置（隐身先载后卸 + 热缓存保持 + 无瞬态进度条）。
static func default_options() -> SceneNavOptions:
	return SceneNavOptions.new()


## 构造进入重型 2.5D/3D 舞台的标准预设：[br]
## - 保持原页面定格垫底，后台并发预载资产与烘烤 Shader；[br]
## - 若耗时低于 [param delay_sec]（默认 200ms）则直接流式切入，超时则平滑浮现按需传入的瞬态 [param overlay_or_path]。
static func heavy_stage(
	overlay_or_path: Variant = null,
	overlay_params: BaseParams = null,
	delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC
) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = SceneLoadOrder.STAGED_LOAD_FIRST
	opts.memory_policy = SceneMemoryPolicy.KEEP_WARM
	opts.overlay_delay_sec = delay_sec
	opts.loading_params = overlay_params
	_assign_overlay_target(opts, overlay_or_path)
	return opts


## 构造退出重型关卡返回大厅/选关页的标准极速退场预设：[br]
## - [b]0ms 抓拍视口净底图托底 + 立即销毁旧舞台削减双倍内存峰值[/b]；[br]
## - 采用 [param dissolve_sec]（默认 140ms）轻快融切揭幕，并在帧率稳定后增量修剪冷缓存。
static func fast_return(dissolve_sec: float = DEFAULT_FAST_DISSOLVE_SEC) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT
	opts.memory_policy = SceneMemoryPolicy.TRIM_AFTER_TRANSITION
	opts.duration_override = dissolve_sec
	return opts


## 构造跨重型大关卡切换或低内存环境下的深度清仓预设：[br]
## - 先抓拍净底图并销毁旧舞台，在遮蔽期内执行 [constant SceneMemoryPolicy.PURGE_UNDER_SHIELD] 清退全部非钉住缓存后再加载新舞台。
static func clean_slate(
	overlay_or_path: Variant = null,
	overlay_params: BaseParams = null,
	delay_sec: float = DEFAULT_OVERLAY_DELAY_SEC
) -> SceneNavOptions:
	var opts := SceneNavOptions.new()
	opts.load_order = SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT
	opts.memory_policy = SceneMemoryPolicy.PURGE_UNDER_SHIELD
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
