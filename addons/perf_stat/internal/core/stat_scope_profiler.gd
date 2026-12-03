extends RefCounted

## 微秒级代码块耗时采样器，支持单帧多次调用累加并同步映射至引擎 Profiler 曲线

const StatRingBuffer = preload("stat_ring_buffer.gd")

const MONITOR_PREFIX: String = "PerfStat/"

var _scopes: Dictionary = {}
var _scope_order: Array[StringName] = []
var _monitor_names: Array[StringName] = []


## 记录指定作用域本轮计时的起始微秒时间戳
func begin_scope(scope_id: StringName) -> void:
	if scope_id.is_empty():
		return
	var slot: Dictionary = _ensure_scope(scope_id)
	slot["start_usec"] = Time.get_ticks_usec()


## 累加本次作用域耗时与调用次数并返回当次毫秒耗时
func end_scope(scope_id: StringName) -> float:
	if scope_id.is_empty() or not _scopes.has(scope_id):
		return 0.0
	var slot: Dictionary = _scopes[scope_id] as Dictionary
	var start_usec: int = int(slot.get("start_usec", 0))
	if start_usec <= 0:
		return 0.0
	var elapsed_usec: int = maxi(0, Time.get_ticks_usec() - start_usec)
	slot["start_usec"] = 0
	slot["frame_usec"] = int(slot["frame_usec"]) + elapsed_usec
	slot["frame_calls"] = int(slot["frame_calls"]) + 1
	return float(elapsed_usec) * 0.001


## 帧尾将本帧各作用域累计耗时提交至环形缓冲并清零当帧累加器
func end_frame() -> void:
	for gid: StringName in _scope_order:
		var slot: Dictionary = _scopes[gid] as Dictionary
		var total_ms: float = float(slot["frame_usec"]) * 0.001
		var calls: int = int(slot["frame_calls"])
		var buf: RefCounted = slot["ring"] as RefCounted
		buf.push(total_ms)
		slot["last_calls"] = calls
		slot["frame_usec"] = 0
		slot["frame_calls"] = 0


## 返回按平滑耗时降序排列的所有作用域统计快照
func get_snapshot() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for gid: StringName in _scope_order:
		var slot: Dictionary = _scopes[gid] as Dictionary
		var buf: RefCounted = slot["ring"] as RefCounted
		var calls: int = int(slot["last_calls"])
		if calls <= 0:
			calls = int(slot["frame_calls"])
		rows.append({
			"id": gid,
			"ema_ms": buf.ema(),
			"peak_ms": buf.peak_window(60),
			"calls": calls,
		})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["ema_ms"]) > float(b["ema_ms"])
	)
	return rows


## 供引擎 Performance 自定义监控器轮询单个作用域平滑毫秒耗时
func get_scope_ema_ms(scope_id: StringName) -> float:
	if not _scopes.has(scope_id):
		return 0.0
	var slot: Dictionary = _scopes[scope_id] as Dictionary
	var buf: RefCounted = slot["ring"] as RefCounted
	return buf.ema()


## 注销全部引擎自定义监控项并清空所有作用域记录
func clear() -> void:
	unregister_monitors()
	_scopes.clear()
	_scope_order.clear()


## 从引擎 Performance 单例卸载已注册的自定义监控曲线
func unregister_monitors() -> void:
	for mon_name: StringName in _monitor_names:
		if Performance.has_custom_monitor(mon_name):
			Performance.remove_custom_monitor(mon_name)
	_monitor_names.clear()


func _ensure_scope(scope_id: StringName) -> Dictionary:
	if _scopes.has(scope_id):
		return _scopes[scope_id] as Dictionary
	var slot: Dictionary = {
		"ring": StatRingBuffer.new(120, 0.15),
		"start_usec": 0,
		"frame_usec": 0,
		"frame_calls": 0,
		"last_calls": 0,
	}
	_scopes[scope_id] = slot
	_scope_order.append(scope_id)

	var mon_name: StringName = StringName(MONITOR_PREFIX + String(scope_id))
	if not Performance.has_custom_monitor(mon_name):
		Performance.add_custom_monitor(
			mon_name,
			Callable(self, "get_scope_ema_ms").bind(scope_id),
			[],
			Performance.MONITOR_TYPE_TIME
		)
		_monitor_names.append(mon_name)
	return slot
