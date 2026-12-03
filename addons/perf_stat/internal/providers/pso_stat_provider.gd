extends PerfStatProvider

## 着色器管线即时编译卡顿监测提供器

## 五类着色器与渲染管线编译计数监视器映射，对应显示字段顺序 Canvas / Mesh / Surface / Draw / Spec
const MONITORS: Array[int] = [
	# 2D CanvasItem 渲染管线着色器编译次数
	Performance.PIPELINE_COMPILATIONS_CANVAS,
	# 3D 网格渲染管线着色器编译次数
	Performance.PIPELINE_COMPILATIONS_MESH,
	# 材质表面通用变体着色器编译次数
	Performance.PIPELINE_COMPILATIONS_SURFACE,
	# 绘制提交期动态渲染状态管线编译次数
	Performance.PIPELINE_COMPILATIONS_DRAW,
	# SPIR-V 常量特化管线编译次数
	Performance.PIPELINE_COMPILATIONS_SPECIALIZATION,
]

var _prev_totals: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0])
var _deltas: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0])
var _initialized: bool = false


func get_group_id() -> StringName:
	return &"pso"


func get_title() -> String:
	return "STAT PSO"


func get_short_label() -> String:
	return "PSO"


func get_column_headers() -> PackedStringArray:
	return PackedStringArray(["TOTAL", "DELTA"])


## 每帧统计五类渲染管线累计编译次数，首次采样仅建基线避免首帧误报增量
func sample(_ctx: Dictionary) -> void:
	for i: int in range(MONITORS.size()):
		var cur: int = int(Performance.get_monitor(MONITORS[i]))
		if _initialized:
			var diff: int = cur - _prev_totals[i]
			if diff > 0:
				_deltas[i] += diff
		_prev_totals[i] = cur
	_initialized = true


## 渲染管线累计总量 TOTAL 与本刷新周期新增编译 DELTA 双列对照表，DELTA 大于 0 时标为 WARN
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	# TOTAL 为进程启动至今累计编译总数，DELTA 为上次卡片刷新至本次之间新增编译数
	var names: Array[String] = ["Canvas", "Mesh", "Surface", "Draw", "Spec"]
	var rows: Array[Dictionary] = []
	for i: int in range(names.size()):
		var d: int = _deltas[i]
		var total: int = _prev_totals[i]
		var sev: int = Severity.WARN if d > 0 else Severity.OK
		rows.append(row_pair(names[i], str(total), "+%d" % d if d > 0 else "0", sev))
		_deltas[i] = 0
	return rows


func reset() -> void:
	_prev_totals.fill(0)
	_deltas.fill(0)
	_initialized = false
