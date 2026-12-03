extends RefCounted

## 可插拔性能指标提供器注册表与运行时组激活状态机

var _order: Array[PerfStatProvider] = []
var _by_id: Dictionary = {}
var _active: Dictionary = {}


## 注册或热替换指定指标提供器并保持原有顺序
func register(provider: PerfStatProvider) -> void:
	if provider == null:
		return
	var gid: StringName = provider.get_group_id()
	if gid.is_empty():
		return
	if _by_id.has(gid):
		unregister(gid)
	_by_id[gid] = provider
	_order.append(provider)
	if not _active.has(gid):
		_active[gid] = false


## 注销指定标识的性能指标提供器
func unregister(group_id: StringName) -> void:
	if not _by_id.has(group_id):
		return
	var old: PerfStatProvider = _by_id[group_id] as PerfStatProvider
	_order.erase(old)
	_by_id.erase(group_id)
	_active.erase(group_id)


## 判断目标指标组标识是否已注册
func has_group(group_id: StringName) -> bool:
	return _by_id.has(group_id)


## 查询指定指标组当前激活状态
func is_active(group_id: StringName) -> bool:
	return bool(_active.get(group_id, false))


## 设置指标组开关状态并在关闭时触发提供器内部采样复位，返回状态是否发生变更
func set_active(group_id: StringName, enabled: bool) -> bool:
	if not _by_id.has(group_id):
		return false
	var prev: bool = bool(_active.get(group_id, false))
	if prev == enabled:
		return false
	_active[group_id] = enabled
	var provider: PerfStatProvider = _by_id[group_id] as PerfStatProvider
	if not enabled and provider != null:
		provider.reset()
	return true


## 翻转指定指标组激活状态并返回最新布尔值
func toggle(group_id: StringName) -> bool:
	if not _by_id.has(group_id):
		return false
	var next_state: bool = not is_active(group_id)
	set_active(group_id, next_state)
	return next_state


## 批量启用或停用所有已注册指标组
func set_all(enabled: bool) -> void:
	for p: PerfStatProvider in _order:
		var gid: StringName = p.get_group_id()
		set_active(gid, enabled)


## 按注册顺序返回全部指标组标识列表
func get_group_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for p: PerfStatProvider in _order:
		out.append(p.get_group_id())
	return out


## 返回当前所有处于激活状态的提供器集合
func get_active_providers() -> Array[PerfStatProvider]:
	var out: Array[PerfStatProvider] = []
	for p: PerfStatProvider in _order:
		if bool(_active.get(p.get_group_id(), false)):
			out.append(p)
	return out


## 判断是否存在至少一个激活的指标组
func any_active() -> bool:
	for p: PerfStatProvider in _order:
		if bool(_active.get(p.get_group_id(), false)):
			return true
	return false


## 判断当前已激活指标组中是否有任意项依赖 GPU 渲染计时
func any_requires_gpu_timing() -> bool:
	for p: PerfStatProvider in _order:
		if bool(_active.get(p.get_group_id(), false)) and p.requires_gpu_timing():
			return true
	return false


## 按标识检索已注册指标提供器实例
func get_provider(group_id: StringName) -> PerfStatProvider:
	if not _by_id.has(group_id):
		return null
	return _by_id[group_id] as PerfStatProvider
