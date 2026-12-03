extends RefCounted

## 纯逻辑运行时性能诊断分析器，负责瓶颈归属、卡顿锁存、PSO 尖峰打点与内存趋势预警

const GRAPH_CAPACITY: int = 240
const HITCH_HOLD_SEC: float = 4.0
const HITCH_FRAME_MS: float = 33.33
const MEM_SAMPLE_INTERVAL: float = 1.0
const MEM_HISTORY_CAP: int = 12
const MEM_LEAK_SLOPE_MIN: float = 4.0
const MIB: float = 1048576.0

const PSO_MONITORS: Array[int] = [
	Performance.PIPELINE_COMPILATIONS_CANVAS,
	Performance.PIPELINE_COMPILATIONS_MESH,
	Performance.PIPELINE_COMPILATIONS_SURFACE,
	Performance.PIPELINE_COMPILATIONS_DRAW,
	Performance.PIPELINE_COMPILATIONS_SPECIALIZATION,
]

var _pso_events: PackedByteArray = PackedByteArray()
var _pso_write_idx: int = 0
var _pso_count: int = 0
var _prev_pso_totals: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0])
var _pso_initialized: bool = false

var _mem_samples: PackedFloat32Array = PackedFloat32Array()
var _mem_times: PackedFloat32Array = PackedFloat32Array()
var _mem_write_idx: int = 0
var _mem_count: int = 0
var _mem_accum: float = 0.0
var _mem_elapsed: float = 0.0
var _mem_slope_mib_min: float = 0.0
var _mem_leaking: bool = false

var _hitch_timer: float = 0.0
var _hitch_text: String = ""
var _hitch_severity: int = PerfStatProvider.Severity.OK
var _hitch_peak_ms: float = 0.0

var _bound_tag: String = "OK"
var _bound_severity: int = PerfStatProvider.Severity.OK


func _init() -> void:
	_pso_events.resize(GRAPH_CAPACITY)
	_pso_events.fill(0)
	_mem_samples.resize(MEM_HISTORY_CAP)
	_mem_samples.fill(0.0)
	_mem_times.resize(MEM_HISTORY_CAP)
	_mem_times.fill(0.0)


## 每帧汇总阶段耗时、PSO 增量与堆内存斜率并更新全部诊断结论
func update(delta: float, ctx: Dictionary, unit_provider: RefCounted) -> void:
	var frame_ms: float = float(ctx.get("frame_ms", 0.0))
	var frame_ema: float = frame_ms
	var game_ema: float = 0.0
	var phys_ema: float = 0.0
	var draw_ema: float = 0.0
	var gpu_ema: float = 0.0
	var game_ms: float = 0.0
	var phys_ms: float = 0.0
	var draw_ms: float = 0.0
	var gpu_ms: float = 0.0

	if unit_provider != null and unit_provider.has_samples():
		var emas: Dictionary = unit_provider.get_stage_emas()
		var latest: Dictionary = unit_provider.get_stage_latest()
		frame_ema = float(emas.get("frame", frame_ms))
		game_ema = float(emas.get("game", 0.0))
		phys_ema = float(emas.get("physics", 0.0))
		draw_ema = float(emas.get("draw", 0.0))
		gpu_ema = float(emas.get("gpu", 0.0))
		game_ms = float(latest.get("game", 0.0))
		phys_ms = float(latest.get("physics", 0.0))
		draw_ms = float(latest.get("draw", 0.0))
		gpu_ms = float(latest.get("gpu", 0.0))
	else:
		game_ms = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		phys_ms = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
		game_ema = game_ms
		phys_ema = phys_ms

	var pso_delta: int = _sample_pso_delta()
	_push_pso_event(pso_delta)

	var bound: Dictionary = classify_bound(frame_ema, game_ema, phys_ema, draw_ema, gpu_ema)
	_bound_tag = str(bound["text"])
	_bound_severity = int(bound["severity"])

	record_hitch_sample(delta, frame_ms, game_ms, phys_ms, draw_ms, gpu_ms, pso_delta)

	var dt: float = maxf(0.0, delta)
	_mem_elapsed += dt
	_mem_accum += dt
	if _mem_accum >= MEM_SAMPLE_INTERVAL:
		_mem_accum = 0.0
		var mem_mib: float = Performance.get_monitor(Performance.MEMORY_STATIC) / MIB
		record_memory_sample(_mem_elapsed, mem_mib)


## 根据五路阶段平滑耗时归属当前主性能瓶颈或 VSync 等待状态
func classify_bound(
	frame_ema: float,
	game_ema: float,
	phys_ema: float,
	draw_ema: float,
	gpu_ema: float
) -> Dictionary:
	var max_stage: float = game_ema
	var tag: String = "GAME"
	if phys_ema > max_stage:
		max_stage = phys_ema
		tag = "PHYS"
	if draw_ema > max_stage:
		max_stage = draw_ema
		tag = "DRAW"
	if gpu_ema > max_stage:
		max_stage = gpu_ema
		tag = "GPU"

	# OK：总帧与最重阶段耗时均低于 60fps 宽裕阈值，当前无性能瓶颈
	if frame_ema <= 14.5 and max_stage <= 12.0:
		return {"text": "OK", "severity": PerfStatProvider.Severity.OK}

	# BOUND: VSYNC：总帧耗时接近刷新周期但 CPU 与 GPU 实际运算占比低，说明主循环在等待垂直同步
	if frame_ema > 15.0 and max_stage < frame_ema * 0.45 and (game_ema + phys_ema + draw_ema) < frame_ema * 0.65:
		return {"text": "BOUND: VSYNC", "severity": PerfStatProvider.Severity.OK}

	# BOUND: GPU / DRAW / PHYS / GAME：按平滑耗时最重阶段归属主瓶颈并结合 16.67/33.33ms 预算定级
	var sev: int = PerfStatProvider.budget_severity(max_stage, 16.67, 33.33)
	if frame_ema >= 16.67 and sev == PerfStatProvider.Severity.OK:
		sev = PerfStatProvider.Severity.WARN
	return {"text": "BOUND: " + tag, "severity": sev}


## 递减锁存计时并在出现超预算掉帧或着色器编译尖峰时锁定归因标签
func record_hitch_sample(
	delta: float,
	frame_ms: float,
	game_ms: float,
	phys_ms: float,
	draw_ms: float,
	gpu_ms: float,
	pso_delta: int
) -> void:
	if _hitch_timer > 0.0:
		_hitch_timer = maxf(0.0, _hitch_timer - maxf(0.0, delta))
		if _hitch_timer <= 0.0:
			_hitch_text = ""
			_hitch_severity = PerfStatProvider.Severity.OK
			_hitch_peak_ms = 0.0

	if pso_delta <= 0 and frame_ms < HITCH_FRAME_MS:
		return

	var cause_text: String = ""
	var sev: int = PerfStatProvider.Severity.WARN
	if pso_delta > 0:
		# HITCH · PSO +N：当帧发生新的着色器或渲染管线即时编译，直接锁定本次编译增量
		cause_text = "HITCH %.1fms · PSO +%d" % [frame_ms, pso_delta]
		sev = PerfStatProvider.Severity.CRIT if frame_ms >= HITCH_FRAME_MS else PerfStatProvider.Severity.WARN
	else:
		var max_val: float = game_ms
		var max_tag: String = "GAME"
		if phys_ms > max_val:
			max_val = phys_ms
			max_tag = "PHYS"
		if draw_ms > max_val:
			max_val = draw_ms
			max_tag = "DRAW"
		if gpu_ms > max_val:
			max_val = gpu_ms
			max_tag = "GPU"
		if max_val < frame_ms * 0.35:
			# HITCH · STALL：单帧超 33.33ms 但引擎各阶段均未占满，多为系统调度阻塞、同步 IO 或切窗停顿
			cause_text = "HITCH %.1fms · STALL" % frame_ms
		else:
			# HITCH · GPU/GAME/DRAW/PHYS：单帧超 33.33ms 时直接标注最重阶段名称与当帧原始毫秒数
			cause_text = "HITCH %.1fms · %s %.1fms" % [frame_ms, max_tag, max_val]
		sev = PerfStatProvider.Severity.CRIT

	if _hitch_text.is_empty() or pso_delta > 0 or frame_ms >= _hitch_peak_ms:
		_hitch_text = cause_text
		_hitch_severity = sev
		_hitch_peak_ms = maxf(_hitch_peak_ms, frame_ms)
		_hitch_timer = HITCH_HOLD_SEC


## 记录静态堆采样点并在累积超过 6 秒后计算每分钟 MiB 增长斜率评估泄漏趋势
func record_memory_sample(elapsed_sec: float, mem_mib: float) -> void:
	_mem_samples[_mem_write_idx] = mem_mib
	_mem_times[_mem_write_idx] = elapsed_sec
	_mem_write_idx = (_mem_write_idx + 1) % MEM_HISTORY_CAP
	if _mem_count < MEM_HISTORY_CAP:
		_mem_count += 1

	if _mem_count < 2:
		_mem_slope_mib_min = 0.0
		_mem_leaking = false
		return

	var oldest_idx: int = 0 if _mem_count < MEM_HISTORY_CAP else _mem_write_idx
	var newest_idx: int = (_mem_write_idx - 1 + MEM_HISTORY_CAP) % MEM_HISTORY_CAP
	var span_sec: float = _mem_times[newest_idx] - _mem_times[oldest_idx]
	if span_sec < 6.0:
		_mem_slope_mib_min = 0.0
		_mem_leaking = false
		return

	# 斜率单位为 MiB/min，同时要求 60% 以上相邻间隔非递减以过滤 GC 锯齿波动
	var slope: float = ((_mem_samples[newest_idx] - _mem_samples[oldest_idx]) / span_sec) * 60.0
	var non_dec_count: int = 0
	for i: int in range(1, _mem_count):
		var prev_i: int = (oldest_idx + i - 1) % MEM_HISTORY_CAP
		var cur_i: int = (oldest_idx + i) % MEM_HISTORY_CAP
		if _mem_samples[cur_i] >= _mem_samples[prev_i]:
			non_dec_count += 1
	var non_dec_ratio: float = float(non_dec_count) / float(_mem_count - 1)
	_mem_slope_mib_min = slope
	_mem_leaking = slope >= MEM_LEAK_SLOPE_MIN and non_dec_ratio >= 0.6


## 返回当前主性能瓶颈诊断徽标
func get_bound_badge() -> Dictionary:
	return {
		"text": _bound_tag,
		"severity": _bound_severity,
	}


## 返回当前仍在锁存期内的最近卡顿归因徽标
func get_hitch_badge() -> Dictionary:
	if _hitch_text.is_empty():
		return {}
	return {
		"text": _hitch_text,
		"severity": _hitch_severity,
	}


## 返回静态堆内存增长斜率与泄漏预警状态
func get_memory_trend() -> Dictionary:
	return {
		"slope": _mem_slope_mib_min,
		"leaking": _mem_leaking,
	}


## 汇总 L1 顶部极简胶囊条所需的实时核心指标与诊断标签
func build_strip_snapshot(unit_provider: RefCounted) -> Dictionary:
	var frame_ms: float = 0.0
	var gpu_ms: float = 0.0
	var fps: float = float(Engine.get_frames_per_second())
	if unit_provider != null and unit_provider.has_samples():
		var emas: Dictionary = unit_provider.get_stage_emas()
		frame_ms = float(emas.get("frame", 0.0))
		gpu_ms = float(emas.get("gpu", 0.0))
		if frame_ms > 0.001:
			fps = 1000.0 / frame_ms

	var draw_calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var vram_mib: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / MIB
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var alert_text: String = ""
	var alert_severity: int = PerfStatProvider.Severity.OK
	if orphans > 0:
		# LEAK N：场景外存在未释放游离孤儿节点总数
		alert_text = "LEAK %d" % orphans
		alert_severity = PerfStatProvider.Severity.CRIT
	elif _mem_leaking:
		# MEM ↑：静态堆内存持续单向增长斜率达到泄漏预警阈值
		alert_text = "MEM ↑"
		alert_severity = PerfStatProvider.Severity.WARN
	elif draw_calls >= 2000:
		# DC N：当帧 Draw Call 批次数突破 2000 严重预算上限
		alert_text = "DC %d" % draw_calls
		alert_severity = PerfStatProvider.Severity.CRIT

	return {
		# fps：由平滑总帧耗时折算的实时帧率
		"fps": fps,
		"fps_severity": PerfStatProvider.inverse_budget_severity(fps, 55.0, 30.0),
		# frame_ms：主循环总帧间隔 EMA 耗时 ms
		"frame_ms": frame_ms,
		"frame_severity": PerfStatProvider.budget_severity(frame_ms, 16.67, 33.33),
		# gpu_ms：视口显卡管线实测着色光栅 EMA 耗时 ms
		"gpu_ms": gpu_ms,
		"gpu_severity": PerfStatProvider.budget_severity(gpu_ms, 16.67, 33.33),
		# draw_calls：当帧渲染提交总批次数
		"draw_calls": draw_calls,
		"dc_severity": PerfStatProvider.budget_severity(float(draw_calls), 800.0, 2000.0),
		# vram_mib：图形驱动当前占用的总显存 MiB
		"vram_mib": vram_mib,
		"bound_tag": _bound_tag,
		"bound_severity": _bound_severity,
		"hitch_text": _hitch_text,
		"hitch_severity": _hitch_severity,
		"alert_text": alert_text,
		"alert_severity": alert_severity,
	}


## 按从旧到新顺序将 PSO 编译事件标记拷贝至外部缓冲
func copy_pso_events(out_bytes: PackedByteArray) -> int:
	if _pso_count == 0 or out_bytes.is_empty():
		return 0
	var n: int = mini(_pso_count, out_bytes.size())
	var start_offset: int = _pso_count - n
	var oldest_idx: int = 0 if _pso_count < GRAPH_CAPACITY else _pso_write_idx
	for i: int in range(n):
		out_bytes[i] = _pso_events[(oldest_idx + start_offset + i) % GRAPH_CAPACITY]
	return n


## 仅清空当前挂起的卡顿锁存条幅
func clear_hitch() -> void:
	_hitch_timer = 0.0
	_hitch_text = ""
	_hitch_severity = PerfStatProvider.Severity.OK
	_hitch_peak_ms = 0.0


## 重置全部事件缓冲、锁存与内存斜率滑窗状态
func reset() -> void:
	_pso_events.fill(0)
	_pso_write_idx = 0
	_pso_count = 0
	_prev_pso_totals.fill(0)
	_pso_initialized = false
	_mem_samples.fill(0.0)
	_mem_times.fill(0.0)
	_mem_write_idx = 0
	_mem_count = 0
	_mem_accum = 0.0
	_mem_elapsed = 0.0
	_mem_slope_mib_min = 0.0
	_mem_leaking = false
	_bound_tag = "OK"
	_bound_severity = PerfStatProvider.Severity.OK
	clear_hitch()


func _sample_pso_delta() -> int:
	var total_delta: int = 0
	for i: int in range(PSO_MONITORS.size()):
		var cur: int = int(Performance.get_monitor(PSO_MONITORS[i]))
		if _pso_initialized:
			var diff: int = cur - _prev_pso_totals[i]
			if diff > 0:
				total_delta += diff
		_prev_pso_totals[i] = cur
	if not _pso_initialized:
		_pso_initialized = true
		return 0
	return total_delta


func _push_pso_event(pso_delta: int) -> void:
	_pso_events[_pso_write_idx] = clampi(pso_delta, 0, 255)
	_pso_write_idx = (_pso_write_idx + 1) % GRAPH_CAPACITY
	if _pso_count < GRAPH_CAPACITY:
		_pso_count += 1
