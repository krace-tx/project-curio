class_name PatchMounter
extends RefCounted

## 分包挂载状态与本进程已加载分包集合追踪器。[br]
##
## [b]核心流程：[/b][br]
## 1. 记录本进程已挂载分包的 SHA-256 摘要与已激活模块标识，决定更新可热挂还是必须重启生效；[br]
## 2. 发布构建强制要求注入自定义 `pack_mounter_cb`，避免裸调受 `.spck` 封禁的 `ProjectSettings.load_resource_pack`。

#region Private State
var _mounted_hashes: Dictionary = {} ## 本进程已热挂载分包映射，键为 pack_id，值为 sha256
var _loaded_packs: Dictionary = {}   ## 本进程已使用或加载过的分包集合，键为 StringName
#endregion


#region State Queries & Tracking
## 清空本进程挂载与分包加载记录，通常在重新配置时调用。
func reset() -> void:
	_mounted_hashes.clear()
	_loaded_packs.clear()


## 标记指定分包已加载至当前进程内存，后续若该分包有新版将强制走重启生效。
func mark_pack_loaded(pack_id: StringName) -> void:
	if pack_id.is_empty():
		return
	_loaded_packs[pack_id] = true


func is_pack_loaded(pack_id: StringName) -> bool:
	return _loaded_packs.has(pack_id)


func is_pack_mounted_with_hash(pack_id: String, expected_sha256: String) -> bool:
	return str(_mounted_hashes.get(pack_id, "")) == expected_sha256


func get_mounted_pack_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for key: Variant in _mounted_hashes.keys():
		ids.append(str(key))
	return ids


func get_loaded_pack_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for key: Variant in _loaded_packs.keys():
		ids.append(key as StringName)
	return ids
#endregion


#region Mount Execution
## 幂等挂载单个分包；优先调用配置注入的自定义挂载器，未提供时回退至 Godot 原生 load_resource_pack。
func mount_pack(pack_path: String, entry: PatchPackEntry, config: PatchConfig) -> Result:
	if is_pack_mounted_with_hash(entry.id, entry.sha256):
		return Result.ok()
	if config != null and config.pack_mounter_cb.is_valid():
		var cb_val: Variant = config.pack_mounter_cb.call(pack_path, entry)
		if cb_val is Result:
			var res: Result = cb_val as Result
			if res.is_err():
				return res
		elif not bool(cb_val):
			return Result.err_code(PatchState.ERR_MOUNT_FAILED, "Pack mounter callback rejected: %s" % entry.id)
	else:
		# 发布态已禁用原生 load_resource_pack，必须通过配置注入 Shield 校验挂载器
		if OS.has_feature("standalone") and not OS.is_debug_build():
			return Result.err_code(
				PatchState.ERR_MOUNT_FAILED,
				"Release build requires pack_mounter_cb for pack: %s" % entry.id
			)
		if not ProjectSettings.load_resource_pack(pack_path, true):
			return Result.err_code(PatchState.ERR_MOUNT_FAILED, "Engine load_resource_pack failed: %s" % entry.id)
	_mounted_hashes[entry.id] = entry.sha256
	return Result.ok()
#endregion
