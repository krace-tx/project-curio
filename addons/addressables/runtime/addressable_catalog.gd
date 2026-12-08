@tool
class_name AddressableCatalog
extends RefCounted

## 运行时寻址目录内存索引与依赖拓扑解析器。
##
## 定位：解析编译期生成的 runtime_catalog.json，维护逻辑键、UID、虚拟路径、标签与分包拓扑映射。
## 核心流程：load_from_file 反序列化 JSON -> 提供 O1 寻址查询 -> expand_group_dependencies 拓扑展开。
## 依赖边界：归属 addons/addressables/runtime，纯精确路径读取，零 DirAccess 目录扫描与外部依赖。

#region Private State
## 逻辑主键到条目字典的映射表。
var _entries: Dictionary = {}

## 引擎原生 UID 字符串到逻辑主键的反向索引表。
var _uid_to_key: Dictionary = {}

## 虚拟路径到逻辑主键的反向索引表。
var _path_to_key: Dictionary = {}

## 标签名到逻辑主键数组的聚合索引表。
var _label_to_keys: Dictionary = {}

## 分包组标识到分组元数据字典的映射表。
var _groups: Dictionary = {}

## 按目录长度降序排列的分组目录前缀映射表，用于归属匹配未建逻辑键的组内脚本。
var _group_prefixes: Array[Dictionary] = []
#endregion


#region Load & Parse
## 清空当前内存目录索引。
func clear() -> void:
	_entries.clear()
	_uid_to_key.clear()
	_path_to_key.clear()
	_label_to_keys.clear()
	_groups.clear()
	_group_prefixes.clear()


## 从精确虚拟路径加载并解析运行时寻址目录 JSON。
func load_from_file(catalog_path: String = AddressableEnums.RUNTIME_CATALOG_PATH) -> bool:
	clear()
	if not FileAccess.file_exists(catalog_path):
		return false
	var raw_text: String = FileAccess.get_file_as_string(catalog_path)
	return load_from_json_string(raw_text)


## 从 JSON 文本反序列化构建全部正向与反向寻址索引。
func load_from_json_string(raw_text: String) -> bool:
	clear()
	if raw_text.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(raw_text)
	if not (parsed is Dictionary):
		return false
	var root: Dictionary = parsed as Dictionary
	var raw_groups: Variant = root.get("groups", {})
	if raw_groups is Dictionary:
		_ingest_groups(raw_groups as Dictionary)
	var raw_entries: Variant = root.get("entries", {})
	if raw_entries is Dictionary:
		_ingest_entries(raw_entries as Dictionary)
	return true
#endregion


#region Queries
## 判断目录是否已加载有效条目或分组。
func is_loaded() -> bool:
	return not _entries.is_empty() or not _groups.is_empty()


## 返回全部已注册逻辑主键列表。
func get_all_keys() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for k: Variant in _entries.keys():
		out.append(str(k))
	out.sort()
	return out


## 返回全部已注册分包组标识列表。
func get_all_groups() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for g: Variant in _groups.keys():
		out.append(str(g))
	out.sort()
	return out


## 将逻辑键、UID 或虚拟路径统一归一化为标准逻辑主键，未命中返回空字符串。
func resolve_canonical_key(query: String) -> String:
	if _entries.has(query):
		return query
	if _uid_to_key.has(query):
		return str(_uid_to_key[query])
	if _path_to_key.has(query):
		return str(_path_to_key[query])
	return ""


## 查询条目完整元数据字典，未命中返回空字典。
func get_entry(query: String) -> Dictionary:
	var canonical: String = resolve_canonical_key(query)
	if canonical.is_empty():
		return {}
	return _entries.get(canonical, {}) as Dictionary


## 查询指定逻辑键、UID 或虚拟路径对应的物理虚拟路径。
func resolve_virtual_path(query: String) -> String:
	var item: Dictionary = get_entry(query)
	if not item.is_empty():
		return str(item.get("path", ""))
	if query.begins_with("res://"):
		return query
	return ""


## 查询指定查询串归属的分包组标识，未纳入分组时返回 base。
func resolve_owning_group(query: String) -> String:
	var item: Dictionary = get_entry(query)
	if not item.is_empty():
		return str(item.get("group", "base"))
	if query.begins_with("res://"):
		for rule: Dictionary in _group_prefixes:
			var pref: String = str(rule.get("prefix", ""))
			if not pref.is_empty() and (query.begins_with(pref) or (query + "/") == pref):
				return str(rule.get("group", "base"))
	return "base"


## 查询指定分包组的元数据字典，未命中返回空字典。
func get_group_meta(group_id: String) -> Dictionary:
	return _groups.get(group_id, {}) as Dictionary


## 查询绑定了指定标签的全部逻辑主键列表。
func get_keys_by_label(label: String) -> PackedStringArray:
	if not _label_to_keys.has(label):
		return PackedStringArray()
	return (_label_to_keys[label] as PackedStringArray).duplicate()


## 按深度优先后序展开目标分包组的全部前置依赖组及自身。
func expand_group_dependencies(group_id: String) -> PackedStringArray:
	var ordered: PackedStringArray = PackedStringArray()
	if group_id.is_empty() or group_id == "base" or not _groups.has(group_id):
		return ordered
	var visited: Dictionary = {}
	_dfs_group(group_id, visited, ordered)
	return ordered
#endregion


#region Internal Indexing
## 导入分组字典表并构建最长目录前缀索引。
func _ingest_groups(raw_groups: Dictionary) -> void:
	_group_prefixes.clear()
	for gid: Variant in raw_groups.keys():
		var meta: Variant = raw_groups[gid]
		if not (meta is Dictionary):
			continue
		var gid_str: String = str(gid)
		var copy: Dictionary = (meta as Dictionary).duplicate(true)
		_groups[gid_str] = copy
		var prefs: Variant = copy.get("prefixes", [])
		if prefs is Array:
			for raw_p: Variant in prefs as Array:
				var p_str: String = str(raw_p).strip_edges()
				if not p_str.is_empty():
					_group_prefixes.append({"prefix": p_str, "group": gid_str})
	_group_prefixes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["prefix"]).length() > str(b["prefix"]).length()
	)


## 导入条目字典表并建立 UID、路径与标签反向索引。
func _ingest_entries(raw_entries: Dictionary) -> void:
	for key_var: Variant in raw_entries.keys():
		var rec_var: Variant = raw_entries[key_var]
		if not (rec_var is Dictionary):
			continue
		var key_str: String = str(key_var)
		var rec: Dictionary = (rec_var as Dictionary).duplicate(true)
		_entries[key_str] = rec
		var vpath: String = str(rec.get("path", ""))
		var uid_str: String = str(rec.get("uid", ""))
		if not vpath.is_empty():
			_path_to_key[vpath] = key_str
		if not uid_str.is_empty():
			_uid_to_key[uid_str] = key_str
		_index_entry_labels(key_str, rec.get("labels", []))


## 将单条目的标签集合追加至标签聚合索引。
func _index_entry_labels(key_str: String, raw_labels: Variant) -> void:
	if not (raw_labels is Array):
		return
	for lb: Variant in raw_labels as Array:
		var lb_str: String = str(lb)
		if lb_str.is_empty():
			continue
		var arr: PackedStringArray = _label_to_keys.get(lb_str, PackedStringArray()) as PackedStringArray
		if not arr.has(key_str):
			arr.append(key_str)
			_label_to_keys[lb_str] = arr


## 递归执行无环依赖后序遍历。
func _dfs_group(gid: String, visited: Dictionary, out_order: PackedStringArray) -> void:
	if visited.has(gid) or not _groups.has(gid):
		return
	visited[gid] = true
	var meta: Dictionary = _groups[gid] as Dictionary
	var deps: Variant = meta.get("deps", [])
	if deps is Array:
		for d: Variant in deps as Array:
			var dep_id: String = str(d)
			if dep_id != "base" and not dep_id.is_empty():
				_dfs_group(dep_id, visited, out_order)
	out_order.append(gid)
#endregion
