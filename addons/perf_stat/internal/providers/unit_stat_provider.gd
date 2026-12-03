extends PerfStatProvider

## 分阶段耗时遥测提供器，覆盖 Frame、Game、Physics、Draw 与 GPU 五路管线预算

const StatRingBuffer = preload("../core/stat_ring_buffer.gd")

const COLOR_FRAME: Color = Color(0.96, 0.38, 0.42)
const COLOR_GAME: Color = Color(0.35, 0.88, 0.62)
const COLOR_PHYS: Color = Color(0.56, 0.70, 0.98)
const COLOR_DRAW: Color = Color(0.32, 0.76, 0.98)
const COLOR_GPU: Color = Color(0.98, 0.78, 0.28)

var _frame_buf: RefCounted = StatRingBuffer.new(240, 0.14)
var _game_buf: RefCounted = StatRingBuffer.new(240, 0.14)
var _phys_buf: RefCounted = StatRingBuffer.new(240, 0.14)
var _draw_buf: RefCounted = StatRingBuffer.new(240, 0.14)
var _gpu_buf: RefCounted = StatRingBuffer.new(240, 0.14)
var _last_sample_tick: int = -1


func get_group_id() -> StringName:
	return &"unit"


func get_title() -> String:
	return "STAT UNIT"


func get_short_label() -> String:
	return "Unit"


func get_column_headers() -> PackedStringArray:
	return PackedStringArray(["AVG", "PEAK"])


## 标题栏直接展示当前帧主瓶颈归属结论
func get_card_badge(ctx: Dictionary) -> Dictionary:
	var analyzer: RefCounted = ctx.get("analyzer", null) as RefCounted
	if analyzer == null:
		return {}
	return analyzer.get_bound_badge()


## 提供 16.67ms 帧预算内各阶段平滑占比分段条
func get_card_visual(_ctx: Dictionary) -> Dictionary:
	return {
		"kind": "stage_bar",
		"budget_ms": 16.67,
		"segments": [
			{"label": "Game", "val": _game_buf.ema(), "color": COLOR_GAME},
			{"label": "Phys", "val": _phys_buf.ema(), "color": COLOR_PHYS},
			{"label": "Draw", "val": _draw_buf.ema(), "color": COLOR_DRAW},
			{"label": "GPU", "val": _gpu_buf.ema(), "color": COLOR_GPU},
		],
	}


## 声明该组依赖 RenderingServer 视口底层 GPU 时间戳测量
func requires_gpu_timing() -> bool:
	return true


## 每帧采集五路管线耗时并按 sample_tick 去重防止多组联动双写
func sample(ctx: Dictionary) -> void:
	var tick: int = int(ctx.get("sample_tick", -1))
	if tick >= 0 and tick == _last_sample_tick:
		return
	_last_sample_tick = tick

	# 主循环真实单帧微秒时间间隔 ms
	var frame_ms: float = float(ctx.get("frame_ms", 0.0))
	# Performance.TIME_PROCESS：游戏脚本与节点 _process 主线程逻辑耗时 ms
	var game_ms: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	# Performance.TIME_PHYSICS_PROCESS：物理固定步进 _physics_process 与碰撞求解耗时 ms
	var phys_ms: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var draw_ms: float = 0.0
	var gpu_ms: float = 0.0
	var vp_rid: RID = ctx.get("viewport_rid", RID()) as RID
	if vp_rid.is_valid():
		# RenderingServer CPU 渲染耗时：主视口场景裁剪与绘制命令提交耗时 ms
		draw_ms = RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)
		# RenderingServer GPU 渲染耗时：显卡管线实际顶点、光栅与片元着色耗时 ms
		gpu_ms = RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)

	_frame_buf.push(frame_ms)
	_game_buf.push(game_ms)
	_phys_buf.push(phys_ms)
	_draw_buf.push(draw_ms)
	_gpu_buf.push(gpu_ms)


## 组装带明确 AVG 与 PEAK 双列及预算进度条的五路对照表，AVG 为 EMA 均值 ms，PEAK 为最近 60 帧最大值 ms
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	return [
		# Frame：总帧间隔耗时与 60 帧峰值 ms
		_stage_row("Frame", _frame_buf, COLOR_FRAME),
		# Game：主线程脚本与场景逻辑耗时与 60 帧峰值 ms
		_stage_row("Game", _game_buf, COLOR_GAME),
		# Physics：物理固定步进求解耗时与 60 帧峰值 ms
		_stage_row("Physics", _phys_buf, COLOR_PHYS),
		# Draw：渲染服务器命令提交 CPU 耗时与 60 帧峰值 ms
		_stage_row("Draw", _draw_buf, COLOR_DRAW),
		# GPU：显卡真实光栅与着色耗时与 60 帧峰值 ms
		_stage_row("GPU", _gpu_buf, COLOR_GPU),
	]


## 判断阶段缓冲是否已累积有效样本
func has_samples() -> bool:
	return _frame_buf.size() > 0


## 返回各阶段平滑均值快照供瓶颈诊断分析器消费
func get_stage_emas() -> Dictionary:
	return {
		"frame": _frame_buf.ema(),
		"game": _game_buf.ema(),
		"physics": _phys_buf.ema(),
		"draw": _draw_buf.ema(),
		"gpu": _gpu_buf.ema(),
	}


## 返回各阶段最新单帧原始样本供瞬时卡顿归因消费
func get_stage_latest() -> Dictionary:
	return {
		"frame": _frame_buf.latest(),
		"game": _game_buf.latest(),
		"physics": _phys_buf.latest(),
		"draw": _draw_buf.latest(),
		"gpu": _gpu_buf.latest(),
	}


## 共享各阶段环形缓冲引用供实时曲线绘制器读取
func get_graph_series() -> Dictionary:
	return {
		"frame": _frame_buf,
		"game": _game_buf,
		"draw": _draw_buf,
		"gpu": _gpu_buf,
	}


func reset() -> void:
	_frame_buf.clear()
	_game_buf.clear()
	_phys_buf.clear()
	_draw_buf.clear()
	_gpu_buf.clear()
	_last_sample_tick = -1


func _stage_row(label: String, buf: RefCounted, bar_col: Color) -> Dictionary:
	var avg_v: float = buf.ema()
	var peak_v: float = buf.peak_window(60)
	return row_pair(
		label,
		"%.2f" % avg_v,
		"%.2f" % peak_v,
		budget_severity(avg_v, 16.67, 33.33),
		avg_v / 16.67,
		bar_col
	)
