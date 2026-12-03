extends RefCounted

## 屏幕左上角调试消息队列，支持按槽位键原地覆写与临时条目滚动消隐

const MAX_EPHEMERAL: int = 24
const DEFAULT_COLOR: Color = Color(0.92, 0.96, 1.0)

var _keyed: Dictionary = {}
var _key_order: Array[StringName] = []
var _ephemeral: Array[Dictionary] = []


## 推入屏幕调试文本，非空 slot_key 原地覆写旧行并重置生存时长
func push(
	text: String,
	color: Color = DEFAULT_COLOR,
	ttl: float = 3.0,
	slot_key: StringName = &""
) -> void:
	var clamped_ttl: float = maxf(0.1, ttl)
	if not slot_key.is_empty():
		if not _keyed.has(slot_key):
			_key_order.append(slot_key)
		_keyed[slot_key] = {
			"text": text,
			"color": color,
			"remaining": clamped_ttl,
			"ttl": clamped_ttl,
			"key": slot_key,
		}
		return

	if _ephemeral.size() >= MAX_EPHEMERAL:
		_ephemeral.pop_front()
	_ephemeral.append({
		"text": text,
		"color": color,
		"remaining": clamped_ttl,
		"ttl": clamped_ttl,
		"key": &"",
	})


## 移除指定固定槽位的常驻调试行
func remove_slot(slot_key: StringName) -> void:
	if _keyed.has(slot_key):
		_keyed.erase(slot_key)
		_key_order.erase(slot_key)


## 清空全部固定槽位与临时滚动调试行
func clear() -> void:
	_keyed.clear()
	_key_order.clear()
	_ephemeral.clear()


## 递减剩余展示时间并原地清理过期条目，返回是否仍存在可绘制消息
func tick(delta: float) -> bool:
	if delta > 0.0:
		var expired_keys: Array[StringName] = []
		for k: StringName in _key_order:
			var entry: Dictionary = _keyed[k] as Dictionary
			var rem: float = float(entry["remaining"]) - delta
			if rem <= 0.0:
				expired_keys.append(k)
			else:
				entry["remaining"] = rem
		for ek: StringName in expired_keys:
			_keyed.erase(ek)
			_key_order.erase(ek)

		var keep_idx: int = 0
		for i: int in range(_ephemeral.size()):
			var entry: Dictionary = _ephemeral[i]
			var rem: float = float(entry["remaining"]) - delta
			if rem > 0.0:
				entry["remaining"] = rem
				_ephemeral[keep_idx] = entry
				keep_idx += 1
		if keep_idx < _ephemeral.size():
			_ephemeral.resize(keep_idx)

	return has_entries()


## 查询当前是否存在未过期调试消息
func has_entries() -> bool:
	return not _keyed.is_empty() or not _ephemeral.is_empty()


## 返回合并排序后的可见条目，固定槽位置顶、临时行随后
func get_visible_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k: StringName in _key_order:
		out.append(_keyed[k] as Dictionary)
	for entry: Dictionary in _ephemeral:
		out.append(entry)
	return out
