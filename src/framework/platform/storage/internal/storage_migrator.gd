class_name StorageMigrator
extends RefCounted

## 存档结构版本演进与迁移链执行器。
##
## 定位：归属 framework/platform/storage/internal，维护按 key_id 隔离的有向版本迁移步骤并拦截高版本存档降级破坏。
## 核心流程：stamp_version 注入版本号 -> migrate_if_needed 沿注册迁移链逐步升级旧字典并校验输出合法性。
## 依赖边界：仅依赖 BaseStorageSystem、StorageItem、FrameworkError 与 Result。

#region Constants
## 存档字典内嵌结构版本号字段名。
const VERSION_FIELD: String = "_schema_version"
## 单次迁移允许的最大步数上限。
const MAX_MIGRATION_STEPS: int = 32
#endregion

#region State
## 各存储键对应的有序迁移步骤数组字典。
var _chains: Dictionary = {}
#endregion


#region Public API
## 注册单步版本迁移函数。
func register_migration(
	key_id: StringName,
	from_version: int,
	to_version: int,
	migrate_fn: Callable
) -> Result:
	if key_id.is_empty():
		return Result.err_code(BaseStorageSystem.ERR_INVALID_MIGRATION, "key_id cannot be empty.")
	if from_version < 0 or to_version <= from_version:
		return Result.err_code(
			BaseStorageSystem.ERR_INVALID_MIGRATION,
			"Invalid migration version range: %d -> %d for '%s'." % [from_version, to_version, String(key_id)]
		)
	if not migrate_fn.is_valid() or migrate_fn.is_null():
		return Result.err_code(BaseStorageSystem.ERR_INVALID_MIGRATION, "Migration callable is invalid for '%s'." % String(key_id))

	if not _chains.has(key_id):
		_chains[key_id] = []
	var steps: Array = _chains[key_id]
	for i: int in range(steps.size()):
		var existing: Dictionary = steps[i]
		if int(existing["from"]) == from_version:
			steps[i] = {"from": from_version, "to": to_version, "fn": migrate_fn}
			return Result.ok()

	steps.append({"from": from_version, "to": to_version, "fn": migrate_fn})
	steps.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["from"]) < int(b["from"]))
	return Result.ok()


## 写入前为启用版本控制的字典注入当前版本号。
func stamp_version(item: StorageItem, data: Variant) -> Variant:
	if item == null or item.schema_version <= 0 or not (data is Dictionary):
		return data
	var dict := (data as Dictionary).duplicate()
	dict[VERSION_FIELD] = item.schema_version
	return dict


## 读取后检查并按版本链执行必要存档迁移。
func migrate_if_needed(item: StorageItem, raw_data: Variant) -> Result:
	if item == null or item.schema_version <= 0 or not (raw_data is Dictionary):
		return Result.ok({"data": raw_data, "migrated": false, "from_version": 0, "to_version": 0})

	var target_ver := item.schema_version
	var current_dict := (raw_data as Dictionary).duplicate(true)
	var saved_ver := int(current_dict.get(VERSION_FIELD, 1))

	if saved_ver == target_ver:
		if not current_dict.has(VERSION_FIELD):
			current_dict[VERSION_FIELD] = target_ver
		return Result.ok({"data": current_dict, "migrated": false, "from_version": saved_ver, "to_version": target_ver})

	if saved_ver > target_ver:
		return Result.err_ex(
			BaseStorageSystem.ERR_VERSION_TOO_NEW,
			"Save data version %d is newer than supported schema_version %d for '%s'." % [saved_ver, target_ver, String(item.key_id)],
			{"key_id": String(item.key_id), "saved_version": saved_ver, "supported_version": target_ver},
			false, null, FrameworkError.CATEGORY_MIGRATION
		)

	return _run_migration_chain(item, current_dict, saved_ver, target_ver)


## 清空已注册的全部迁移链。
func clear() -> void:
	_chains.clear()
#endregion


#region Internal Helpers
func _run_migration_chain(item: StorageItem, start_dict: Dictionary, saved_ver: int, target_ver: int) -> Result:
	var current_dict := start_dict
	var cur_ver := saved_ver
	var step_count := 0
	var steps: Array = _chains.get(item.key_id, [])

	while cur_ver < target_ver:
		step_count += 1
		if step_count > MAX_MIGRATION_STEPS:
			return Result.err_ex(
				BaseStorageSystem.ERR_MIGRATION_LOOP,
				"Exceeded max migration steps %d for '%s'." % [MAX_MIGRATION_STEPS, String(item.key_id)],
				{"key_id": String(item.key_id), "from_version": saved_ver, "target_version": target_ver},
				false, null, FrameworkError.CATEGORY_MIGRATION
			)

		var matched_step := _find_migration_step(steps, cur_ver)
		if matched_step.is_empty():
			return Result.err_ex(
				BaseStorageSystem.ERR_MIGRATION_MISSING,
				"Missing migration step from v%d to v%d for '%s'." % [cur_ver, target_ver, String(item.key_id)],
				{"key_id": String(item.key_id), "current_version": cur_ver, "target_version": target_ver},
				false, null, FrameworkError.CATEGORY_MIGRATION
			)

		var step_res := _execute_migration_step(item, current_dict, matched_step, cur_ver)
		if step_res.is_err():
			return step_res
		current_dict = step_res.value as Dictionary
		cur_ver = int(matched_step["to"])
		current_dict[VERSION_FIELD] = cur_ver

	current_dict[VERSION_FIELD] = target_ver
	return Result.ok({
		"data": current_dict,
		"migrated": true,
		"from_version": saved_ver,
		"to_version": target_ver,
	})


static func _find_migration_step(steps: Array, cur_ver: int) -> Dictionary:
	for step: Dictionary in steps:
		if int(step["from"]) == cur_ver:
			return step
	return {}


static func _execute_migration_step(item: StorageItem, current_dict: Dictionary, step: Dictionary, cur_ver: int) -> Result:
	var fn: Callable = step["fn"]
	var next_ver := int(step["to"])
	var step_out: Variant = fn.call(current_dict.duplicate(true))

	if step_out is Result:
		var step_res := step_out as Result
		if step_res.is_err():
			return Result.err_ex(
				BaseStorageSystem.ERR_MIGRATION_FAILED,
				"Migration v%d -> v%d failed for '%s': %s" % [cur_ver, next_ver, String(item.key_id), step_res.error_message()],
				{"key_id": String(item.key_id), "from": cur_ver, "to": next_ver},
				false, step_res.error, FrameworkError.CATEGORY_MIGRATION
			)
		step_out = step_res.value

	if not (step_out is Dictionary):
		return Result.err_ex(
			BaseStorageSystem.ERR_MIGRATION_INVALID_OUTPUT,
			"Migration v%d -> v%d for '%s' did not return a Dictionary." % [cur_ver, next_ver, String(item.key_id)],
			{"key_id": String(item.key_id), "from": cur_ver, "to": next_ver},
			false, null, FrameworkError.CATEGORY_MIGRATION
		)

	return Result.ok((step_out as Dictionary).duplicate(true))
#endregion
