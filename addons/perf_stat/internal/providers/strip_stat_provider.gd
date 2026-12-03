extends PerfStatProvider

## 顶部 L1 极简状态胶囊条开关标识提供器，与 unit 组共用环形样本缓冲
## L1 胶囊条汇总展示：FPS 平滑帧率、Frame 总耗时、GPU 显卡耗时、DC 渲染批次数、VRAM 显存 MiB、BOUND 主瓶颈归属、HITCH 4 秒卡顿锁存与 ALERT 泄漏过载提示

var _unit_provider: RefCounted = null


func _init(p_unit_provider: RefCounted = null) -> void:
	_unit_provider = p_unit_provider


func get_group_id() -> StringName:
	return &"strip"


func get_title() -> String:
	return "PERF STRIP"


func get_short_label() -> String:
	return "Strip"


## 顶部状态条需要展示实时 GPU 耗时与主瓶颈归属
func requires_gpu_timing() -> bool:
	return true


## 委托核心阶段采样器采集数据，依靠 sample_tick 避免多组同帧重复采样
func sample(ctx: Dictionary) -> void:
	if _unit_provider != null:
		_unit_provider.sample(ctx)


## 返回空数组跳过右侧卡片渲染，数据统一交由顶部 L1 胶囊条呈现
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	return []


func reset() -> void:
	pass
