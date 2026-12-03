extends RefCounted

## 固定容量零堆分配浮点环形缓冲区，支持平滑均值与滚动分位数统计

var _capacity: int = 240
var _samples: PackedFloat32Array = PackedFloat32Array()
var _scratch: PackedFloat32Array = PackedFloat32Array()
var _write_idx: int = 0
var _count: int = 0
var _ema: float = 0.0
var _ema_alpha: float = 0.12
var _has_ema: bool = false


func _init(p_capacity: int = 240, p_ema_alpha: float = 0.12) -> void:
	_capacity = maxi(4, p_capacity)
	_ema_alpha = clampf(p_ema_alpha, 0.01, 1.0)
	_samples.resize(_capacity)
	_samples.fill(0.0)
	_scratch.resize(_capacity)
	_scratch.fill(0.0)


## O1 原地覆写最旧样本并递推更新指数滑动均值
func push(value: float) -> void:
	_samples[_write_idx] = value
	_write_idx = (_write_idx + 1) % _capacity
	if _count < _capacity:
		_count += 1
	if not _has_ema:
		_ema = value
		_has_ema = true
	else:
		_ema = lerpf(_ema, value, _ema_alpha)


## 清空历史采样与平滑状态
func clear() -> void:
	_samples.fill(0.0)
	_write_idx = 0
	_count = 0
	_ema = 0.0
	_has_ema = false


## 返回缓冲区额定容量
func capacity() -> int:
	return _capacity


## 返回当前已写入有效样本总数
func size() -> int:
	return _count


## 返回最近一次写入的原始样本值
func latest() -> float:
	if _count == 0:
		return 0.0
	var last_idx: int = (_write_idx - 1 + _capacity) % _capacity
	return _samples[last_idx]


## 返回当前指数平滑均值
func ema() -> float:
	return _ema


## 返回最近指定帧窗口内的最大峰值
func peak_window(sample_window: int = 60) -> float:
	if _count == 0:
		return 0.0
	var n: int = mini(_count, maxi(1, sample_window))
	var peak: float = -INF
	for i: int in range(n):
		var idx: int = (_write_idx - 1 - i + _capacity) % _capacity
		var v: float = _samples[idx]
		if v > peak:
			peak = v
	return peak


## 估算活跃窗口指定高分位数用于计算 1% Low 掉帧下限
func percentile_high(ratio: float = 0.99) -> float:
	if _count == 0:
		return 0.0
	var start_idx: int = 0 if _count < _capacity else _write_idx
	for i: int in range(_count):
		_scratch[i] = _samples[(start_idx + i) % _capacity]
	# 复用预分配 _scratch 原地插入排序，彻底避免 slice 堆分配造成观察者抖动
	for i: int in range(1, _count):
		var key: float = _scratch[i]
		var j: int = i - 1
		while j >= 0 and _scratch[j] > key:
			_scratch[j + 1] = _scratch[j]
			j -= 1
		_scratch[j + 1] = key
	var rank: int = clampi(int(ceilf(float(_count - 1) * clampf(ratio, 0.0, 1.0))), 0, _count - 1)
	return _scratch[rank]


## 按从旧到新时序将样本拷贝至调用方复用数组并返回实际写入数量
func copy_ordered(out_values: PackedFloat32Array) -> int:
	if _count == 0:
		return 0
	var n: int = mini(_count, out_values.size())
	var start_offset: int = _count - n
	var oldest_idx: int = 0 if _count < _capacity else _write_idx
	for i: int in range(n):
		out_values[i] = _samples[(oldest_idx + start_offset + i) % _capacity]
	return n
