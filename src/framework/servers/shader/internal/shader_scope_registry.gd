class_name ShaderScopeRegistry
extends RefCounted

## 着色器作用域注册表与跨作用域引用计数 Pin 租约内核。[br]
##
## [b]核心流程：[/b][br]
## 1. 登记作用域预热配置并追踪各作用域租约计数，防止共享着色器被提前解钉卸载；[br]
## 2. 仅当路径全局 Pin 引用计数归零时返回待解钉路径清单，供 [ShaderSystem] 交由 `App.asset` 释放。

const ERR_INVALID_SCOPE: String = "Shader.InvalidScope"
const ERR_INVALID_CONFIG: String = "Shader.InvalidConfig"


#region 内部条目类型
class _ScopeEntry extends RefCounted:
	var scope_id: StringName = &""
	var config: ShaderWarmupConfig = null
	var lease_count: int = 0
	var pinned_paths: Array[String] = []

	## 初始化单条作用域注册记录，绑定唯一标识与预热配置。
	func _init(p_id: StringName, p_cfg: ShaderWarmupConfig) -> void:
		scope_id = p_id
		config = p_cfg
#endregion


#region 私有状态
var _scopes: Dictionary = {} ## StringName -> _ScopeEntry
var _path_pin_counts: Dictionary = {} ## String -> int
#endregion


#region 作用域注册管理
## 注册或覆盖更新指定作用域的预热配置，仅校验入参并记录元数据。
func register(scope_id: StringName, config: ShaderWarmupConfig) -> Result:
	if scope_id.is_empty():
		return Result.err_code(ERR_INVALID_SCOPE, "Shader scope ID cannot be empty.")
	if config == null:
		return Result.err_code(ERR_INVALID_CONFIG, "ShaderWarmupConfig cannot be null for scope '%s'." % String(scope_id))

	if _scopes.has(scope_id):
		var existing: _ScopeEntry = _scopes[scope_id] as _ScopeEntry
		existing.config = config
	else:
		_scopes[scope_id] = _ScopeEntry.new(scope_id, config)
	return Result.ok()


## 注销作用域并清空其租约计数，返回引用归零后需从资产缓存解钉的路径列表。
func unregister(scope_id: StringName) -> Array[String]:
	if not _scopes.has(scope_id):
		return []
	var entry: _ScopeEntry = _scopes[scope_id] as _ScopeEntry
	var unpin_paths: Array[String] = _release_entry_pins(entry)
	entry.lease_count = 0
	_scopes.erase(scope_id)
	return unpin_paths


## 查询指定作用域标识是否已完成注册。
func has_scope(scope_id: StringName) -> bool:
	return _scopes.has(scope_id)


## 读取指定作用域关联的预热配置资源，未注册时返回 null。
func get_config(scope_id: StringName) -> ShaderWarmupConfig:
	if not _scopes.has(scope_id):
		return null
	return (_scopes[scope_id] as _ScopeEntry).config


## 判断指定作用域当前是否持有大于 0 的活跃租约计数。
func is_active(scope_id: StringName) -> bool:
	if not _scopes.has(scope_id):
		return false
	return (_scopes[scope_id] as _ScopeEntry).lease_count > 0
#endregion


#region 租约与 Pin 引用计数
## 递增指定作用域的活跃租约计数并返回更新后的计数值。
func increment_lease(scope_id: StringName) -> int:
	if not _scopes.has(scope_id):
		return 0
	var entry: _ScopeEntry = _scopes[scope_id] as _ScopeEntry
	entry.lease_count += 1
	return entry.lease_count


## 递减指定作用域租约计数；仅当计数归零时释放其独占 Pin 并返回待解钉路径。
func decrement_lease(scope_id: StringName) -> Array[String]:
	if not _scopes.has(scope_id):
		return []
	var entry: _ScopeEntry = _scopes[scope_id] as _ScopeEntry
	if entry.lease_count <= 0:
		return []
	entry.lease_count -= 1
	if entry.lease_count > 0:
		return []
	return _release_entry_pins(entry)


## 为激活态作用域提交已加载资源 Pin 记录，仅返回首次从 0 升至 1 的新增路径。
func commit_pins(scope_id: StringName, paths: Array[String]) -> Array[String]:
	if not _scopes.has(scope_id):
		return []
	var entry: _ScopeEntry = _scopes[scope_id] as _ScopeEntry
	if entry.lease_count <= 0:
		return []

	var newly_pinned: Array[String] = []
	var existing_set: Dictionary = {}
	for existing_path: String in entry.pinned_paths:
		existing_set[existing_path] = true

	for p: String in paths:
		if p.is_empty() or existing_set.has(p):
			continue
		existing_set[p] = true
		entry.pinned_paths.append(p)
		var prev_count: int = int(_path_pin_counts.get(p, 0))
		_path_pin_counts[p] = prev_count + 1
		if prev_count == 0:
			newly_pinned.append(p)
	return newly_pinned


## 清空全部作用域注册与引用计数状态，返回所有尚处于 Pin 态的资源路径以便统一解钉。
func clear_all() -> Array[String]:
	var all_pinned: Array[String] = []
	for key: Variant in _path_pin_counts.keys():
		all_pinned.append(str(key))
	_path_pin_counts.clear()
	_scopes.clear()
	return all_pinned
#endregion


#region 运行期诊断查询
## 汇总当前全部租约计数大于 0 的活跃作用域标识列表。
func get_active_scope_ids() -> Array[StringName]:
	var active: Array[StringName] = []
	for key: Variant in _scopes.keys():
		var sid: StringName = key as StringName
		var entry: _ScopeEntry = _scopes[sid] as _ScopeEntry
		if entry != null and entry.lease_count > 0:
			active.append(sid)
	return active


## 为全部已注册作用域生成只读诊断快照列表。
func get_snapshots() -> Array[ShaderScopeSnapshot]:
	var result: Array[ShaderScopeSnapshot] = []
	for key: Variant in _scopes.keys():
		var entry: _ScopeEntry = _scopes[key] as _ScopeEntry
		if entry == null or entry.config == null:
			continue
		var snap := ShaderScopeSnapshot.new()
		snap.scope_id = entry.scope_id
		snap.lease_count = entry.lease_count
		snap.is_active = entry.lease_count > 0
		snap.path_count = entry.config.shader_paths.size()
		snap.pinned_count = entry.pinned_paths.size()
		snap.pin_in_asset_cache = entry.config.pin_in_asset_cache
		snap.frame_budget_ms = entry.config.frame_budget_ms
		result.append(snap)
	return result


## 查询单个资源路径在全部作用域中累计的 Pin 引用计数。
func get_pin_ref_count(path: String) -> int:
	return int(_path_pin_counts.get(path, 0))
#endregion


#region 内部清理辅助
## 扣减单条作用域名下全部资源的全局 Pin 计数，收集归零路径并清空该条目的已钉清单。
func _release_entry_pins(entry: _ScopeEntry) -> Array[String]:
	var to_unpin: Array[String] = []
	for p: String in entry.pinned_paths:
		if not _path_pin_counts.has(p):
			continue
		var next_count: int = int(_path_pin_counts[p]) - 1
		if next_count <= 0:
			_path_pin_counts.erase(p)
			to_unpin.append(p)
		else:
			_path_pin_counts[p] = next_count
	entry.pinned_paths.clear()
	return to_unpin
#endregion
