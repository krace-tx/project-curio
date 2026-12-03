extends PerfStatProvider

## 帧率、1% Low 掉帧底线、平滑帧耗时与滑动峰值指标提供器

const StatRingBuffer = preload("../core/stat_ring_buffer.gd")

var _frame_ring: RefCounted = StatRingBuffer.new(240, 0.12)


func get_group_id() -> StringName:
	return &"fps"


func get_title() -> String:
	return "STAT FPS"


func get_short_label() -> String:
	return "FPS"


## 若当前处于最近卡顿锁存窗口内在标题栏提示 HITCH 徽标
func get_card_badge(ctx: Dictionary) -> Dictionary:
	var analyzer: RefCounted = ctx.get("analyzer", null) as RefCounted
	if analyzer == null:
		return {}
	var hitch: Dictionary = analyzer.get_hitch_badge()
	if hitch.is_empty():
		return {}
	return {
		"text": "HITCH",
		"severity": int(hitch.get("severity", Severity.WARN)),
	}


## 在卡片底部内嵌 28px 迷你帧耗时趋势折线图
func get_card_visual(_ctx: Dictionary) -> Dictionary:
	return {
		"kind": "sparkline",
		"ring": _frame_ring,
		"max_ms": 40.0,
		"budget_ms": 16.67,
		"color": Color(0.38, 0.86, 0.66),
	}


## 每帧写入原始帧耗时样本至环形缓冲区
func sample(ctx: Dictionary) -> void:
	_frame_ring.push(float(ctx.get("frame_ms", 0.0)))


## 输出 FPS、1% Low 与带预算占比条的毫秒级耗时判定行
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	var ema_ms: float = _frame_ring.ema()
	var peak_ms: float = _frame_ring.peak_window(60)
	var p99_ms: float = _frame_ring.percentile_high(0.99)
	var avg_fps: float = (1000.0 / ema_ms) if ema_ms > 0.001 else float(Engine.get_frames_per_second())
	var low_fps: float = (1000.0 / p99_ms) if p99_ms > 0.001 else avg_fps

	return [
		# FPS：基于每帧真实微秒间隔 Time.get_ticks_usec 经 EMA 平滑折算的实时帧率，阈值 55/30 FPS
		row("FPS", "%.1f" % avg_fps, inverse_budget_severity(avg_fps, 55.0, 30.0)),
		# 1% Low：最近 240 帧耗时分布第 99 百分位折算出的最慢 1% 长尾帧率下限，阈值 45/24 FPS
		row("1% Low", "%.1f" % low_fps, inverse_budget_severity(low_fps, 45.0, 24.0)),
		# Frame：主循环单帧总耗时 EMA 平滑值 ms，含逻辑、物理、提交与垂直同步等待，阈值 16.67/33.33 ms
		row("Frame", "%.2f ms" % ema_ms, budget_severity(ema_ms, 16.67, 33.33), ema_ms / 16.67),
		# Peak：最近 60 帧滑动窗口内观测到的最大单帧耗时峰值 ms，阈值 20.0/35.0 ms
		row("Peak", "%.2f ms" % peak_ms, budget_severity(peak_ms, 20.0, 35.0), peak_ms / 16.67),
	]


func reset() -> void:
	_frame_ring.clear()
