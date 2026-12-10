class_name PatchMountBootStep
extends BaseBootStep

## 本地补丁看门狗自检与已落盘分包预挂载步骤。
##
## 定位：在任何业务模块资产进入内存前，完成启动看门狗计数、异常版本自动回滚与本地生效补丁预挂载。
## 核心流程：检查 patch_enabled -> 记录看门狗启动次数 -> 预挂载本地生效分包 -> 回写挂载事实至 BootContext。
## 依赖边界：归属 src/game/bootstrap/steps，严格执行纯本地离线操作，不发起阻塞式远端网络下载。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"patch_mount"

## 本地补丁预挂载日志标签。
const _LOG_TAG: String = "BootPatch"
#endregion


#region BaseBootStep Contract
## 返回本地补丁预挂载步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 执行本地看门狗检查并将已生效热更新分包预挂载至虚拟文件系统。
func execute_async(ctx: BootContext) -> Result:
	if App.patch == null or ctx.env_config == null or not ctx.env_config.patch_enabled:
		return Result.ok()
	var attempt_res: Result = _record_watchdog_attempt(ctx)
	if attempt_res.is_err():
		return attempt_res
	return _mount_active_packs(ctx)
#endregion


#region Internal Helpers
## 递增本地启动看门狗计数并在触发自动回滚时记录告警与上下文标记。
func _record_watchdog_attempt(ctx: BootContext) -> Result:
	var attempt_res: Result = App.patch.record_boot_attempt()
	if attempt_res.is_err() or not (attempt_res.value is Dictionary):
		return attempt_res
	var attempt_info: Dictionary = attempt_res.value as Dictionary
	ctx.patch_rolled_back = bool(attempt_info.get("rolled_back", false))
	if ctx.patch_rolled_back and App.logger != null:
		App.logger.warn(_LOG_TAG, "Watchdog rolled back active patch manifest; blacklisted_seq=%s" % str(
			attempt_info.get("blacklisted_seq", -1)
		))
	return Result.ok()


## 预挂载本地已生效的热更新分包列表并回写已挂载分包标识集合。
func _mount_active_packs(ctx: BootContext) -> Result:
	var mount_res: Result = App.patch.mount_active_packs_on_boot()
	if mount_res.is_err() or not (mount_res.value is Dictionary):
		return mount_res
	var mount_info: Dictionary = mount_res.value as Dictionary
	ctx.patch_mounted_packs = _extract_packed_strings(mount_info.get("mounted_packs", PackedStringArray()))
	return Result.ok()


## 将动态集合值安全规整为独立副本 PackedStringArray。
static func _extract_packed_strings(raw_packs: Variant) -> PackedStringArray:
	if raw_packs is PackedStringArray:
		return (raw_packs as PackedStringArray).duplicate()
	var packs: PackedStringArray = PackedStringArray()
	if raw_packs is Array:
		for item: Variant in raw_packs as Array:
			packs.append(str(item))
	return packs
#endregion
