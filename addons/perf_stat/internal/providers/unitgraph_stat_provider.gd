extends PerfStatProvider

## 实时四通道帧耗时折线图开关标识提供器，与 unit 组共用 240 帧环形样本缓冲
## 右下角曲线图展示：Frm 总帧耗时红线、Game 脚本逻辑绿线、Draw 提交蓝线、GPU 显卡耗时琥珀线、16.67/33.33ms 预算线与洋红 PSO 着色器编译脉冲竖线

var _unit_provider: RefCounted = null


func _init(p_unit_provider: RefCounted = null) -> void:
	_unit_provider = p_unit_provider


func get_group_id() -> StringName:
	return &"unitgraph"


func get_title() -> String:
	return "UNIT GRAPH"


func get_short_label() -> String:
	return "Graph"


## 仅开启曲线图时同样触发 GPU 时间戳采样
func requires_gpu_timing() -> bool:
	return true


## 直接委托阶段提供器采集样本，由 sample_tick 自动确保单帧只写入一次
func sample(ctx: Dictionary) -> void:
	if _unit_provider != null:
		_unit_provider.sample(ctx)


## 返回空数组跳过右上角文字卡片生成，只保留右下角实时折线图
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	return []


func reset() -> void:
	pass
