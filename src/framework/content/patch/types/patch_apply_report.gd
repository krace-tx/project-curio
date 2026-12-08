class_name PatchApplyReport
extends RefCounted

## 单次热更新执行或按需模块准备完成后的结构化诊断报告。

#region Report Fields
## 本次热更新事务的最终生效结果枚举。
var outcome: PatchState.ApplyOutcome = PatchState.ApplyOutcome.NO_CHANGES

## 本次事务完成后生效或已提交的发版序列号。
var release_seq: int = 0

## 本次事务实际从远端完成下载并校验的分包标识列表。
var downloaded_packs: PackedStringArray = PackedStringArray()

## 本次事务在当前进程内完成热挂载的分包标识列表。
var mounted_packs: PackedStringArray = PackedStringArray()

## 是否需要宿主执行退出并重新进入游戏以使新清单生效。
var restart_required: bool = false

## 是否命中整包强更基线，须引导用户前往渠道升级客户端。
var force_update_required: bool = false

## 按需分包准备流程对应的目标分包标识；启动阶段整批更新时为空。
var pack_id: StringName = &""

## 本次事务从开始到结束的总耗时，单位毫秒。
var elapsed_ms: int = 0
#endregion


## 转换为只读诊断字典，供事件载荷与日志记录使用。
func to_dict() -> Dictionary:
	return {
		"outcome": outcome,
		"release_seq": release_seq,
		"downloaded_packs": downloaded_packs,
		"mounted_packs": mounted_packs,
		"restart_required": restart_required,
		"force_update_required": force_update_required,
		"pack_id": String(pack_id),
		"elapsed_ms": elapsed_ms,
	}
