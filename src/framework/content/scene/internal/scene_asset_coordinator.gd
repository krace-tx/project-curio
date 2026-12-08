class_name SceneAssetCoordinator
extends RefCounted

## 场景资产预载、栈级引用计数 Pin 租约与错峰内存修剪执行器。[br]
##
## [b]核心职责：[/b][br]
## 1. [b]栈感知引用计数租约[/b]：多栈层共享同一资源时按引用计数维护 [method BaseAssetSystem.pin]，仅当全部持有栈帧销毁后才 [code]unpin[/code]；[br]
## 2. [b]资产加载桥接[/b]：封装主场景 [PackedScene] 加载与动态资产批量预载；[br]
## 3. [b]错峰内存执行[/b]：严格在净底图遮蔽期或转场彻底落定 1 帧后的可取消空闲窗口执行缓存回收。

#region Error Codes & State
const ERR_NOT_FOUND: String = "Scene.NotFound"
const ERR_INVALID_SCENE: String = "Scene.InvalidScene"

var _asset_service: BaseAssetSystem = null
var _pin_ref_counts: Dictionary = {} ## String -> int
#endregion


#region Lifecycle & Configuration
func _init(asset_service: BaseAssetSystem = null) -> void:
	_asset_service = asset_service


func set_asset_service(asset_service: BaseAssetSystem) -> void:
	_asset_service = asset_service


func dispose() -> void:
	release_all()
#endregion


#region Existence & PackedScene Loading
## 检查目标场景路径在磁盘或缓存中是否存在（用于在先卸后载销毁旧场前同步拦截无效路径）。
func exists(path: String) -> bool:
	if path.is_empty():
		return false
	if _asset_service != null and _asset_service.has_cached(path):
		return true
	return ResourceLoader.exists(path)


## 异步加载目标场景 [PackedScene] 并回调底层进度（[code]0.0 ~ 1.0[/code]）。
func load_packed_scene(path: String, on_progress: Callable = Callable()) -> Result:
	var packed: PackedScene = null
	if _asset_service != null:
		var loaded: Result = await _asset_service.load(path, on_progress)
		if loaded.is_err():
			return loaded
		packed = loaded.value as PackedScene
	else:
		if not ResourceLoader.exists(path):
			return Result.err_ex(
				ERR_NOT_FOUND,
				"Scene file not found: %s" % path,
				{"path": path},
				false,
				ERR_FILE_NOT_FOUND,
				FrameworkError.CATEGORY_NOT_FOUND
			)
		packed = ResourceLoader.load(path) as PackedScene
		if on_progress.is_valid():
			on_progress.call(1.0)

	if packed == null:
		return Result.err_ex(
			ERR_INVALID_SCENE,
			"Resource is not a PackedScene: %s." % path,
			{"path": path},
			false,
			null,
			FrameworkError.CATEGORY_VALIDATION
		)
	return Result.ok(packed)


## 批量并发预加载场景声明的动态依赖资源。
func preload_dependencies(paths: Array[String], on_progress: Callable = Callable()) -> Result:
	if paths.is_empty():
		if on_progress.is_valid():
			on_progress.call(1.0)
		return Result.ok({})
	if _asset_service != null:
		return await _asset_service.preload_batch(paths, on_progress)

	var loaded_map: Dictionary = {}
	var total: int = paths.size()
	for i in range(total):
		var p: String = paths[i]
		if p.is_empty():
			continue
		if not ResourceLoader.exists(p):
			return Result.err_code(ERR_NOT_FOUND, "Dependency asset not found: '%s'." % p)
		loaded_map[p] = ResourceLoader.load(p)
		if on_progress.is_valid():
			on_progress.call(float(i + 1) / float(total))
	return Result.ok(loaded_map)
#endregion


#region Reference-Counted Stack Pin Leases
## 为新入栈帧申请一组资产的引用计数 Pin 租约，返回去重后的租约路径列表。
func acquire_lease(paths: Array[String]) -> Array[String]:
	var leased: Array[String] = []
	var seen: Dictionary = {}
	for path: String in paths:
		if path.is_empty() or seen.has(path):
			continue
		seen[path] = true
		leased.append(path)
		var prev_count: int = int(_pin_ref_counts.get(path, 0))
		_pin_ref_counts[path] = prev_count + 1
		if prev_count == 0 and _asset_service != null:
			_asset_service.pin(path)
	return leased


## 释放退栈帧持有的资产租约；当某路径引用计数归零时自动解除 [BaseAssetSystem] 钉住。
func release_lease(leased_paths: Array[String]) -> void:
	for path: String in leased_paths:
		if path.is_empty() or not _pin_ref_counts.has(path):
			continue
		var next_count: int = int(_pin_ref_counts[path]) - 1
		if next_count <= 0:
			_pin_ref_counts.erase(path)
			if _asset_service != null:
				_asset_service.unpin(path)
		else:
			_pin_ref_counts[path] = next_count


## 强制释放全部栈租约（供停机销毁使用）。
func release_all() -> void:
	if _asset_service != null:
		for path: String in _pin_ref_counts:
			_asset_service.unpin(path)
	_pin_ref_counts.clear()


## 查询某资源路径当前的栈级租约引用计数（供测试与诊断使用）。
func get_pin_ref_count(path: String) -> int:
	return int(_pin_ref_counts.get(path, 0))
#endregion


#region Tiered Memory Reclamation Execution
## 在净底图遮蔽且旧场景刚销毁后执行遮蔽期深度清理。
func apply_under_shield_policy(policy: int) -> void:
	if policy == SceneNavOptions.MemoryPolicy.PURGE_UNDER_SHIELD and _asset_service != null:
		_asset_service.purge_unpinned()


## 在转场动画完全结束并退让一帧后，在可取消窗口内执行增量水位修剪。
func apply_post_transition_policy(host_node: Node, policy: int, token: CancellationToken) -> void:
	if policy != SceneNavOptions.MemoryPolicy.TRIM_AFTER_TRANSITION or _asset_service == null:
		return
	if token != null and token.is_cancelled():
		return
	if is_instance_valid(host_node) and host_node.is_inside_tree():
		await host_node.get_tree().process_frame
	if token != null and token.is_cancelled():
		return
	_asset_service.trim()
#endregion
