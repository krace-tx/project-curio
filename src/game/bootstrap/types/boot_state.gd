class_name BootState
extends RefCounted

## 冷启动运行态活状态快照。
##
## 定位：记录冷启阶段、当前或失败步骤位置、分步耗时与末次故障信息，供诊断与断点重试使用。
## 核心流程：由 BootPipeline 在步进、就绪与失败时更新；处于 FAILED 态时 step_index 即为断点重试起点。
## 依赖边界：归属 src/game/bootstrap/types，仅依赖框架错误模型 FrameworkError。

#region Enums
## 冷启动主状态机阶段枚举。
enum Phase {
	IDLE = 0,
	RUNNING = 1,
	READY = 2,
	FAILED = 3,
}
#endregion


#region Live State Fields
## 当前冷启动阶段状态。
var phase: Phase = Phase.IDLE

## 当前执行中或停驻失败的步骤下标。
var step_index: int = -1

## 本次管线包含的总步骤数量。
var total_steps: int = 0

## 当前执行中或停驻失败的步骤唯一标识。
var current_step_id: StringName = &""

## 本次冷启动累计耗时，单位毫秒。
var total_elapsed_ms: int = 0

## 各已完成步骤的耗时统计映射，键为步骤名，值为毫秒数。
var step_metrics_ms: Dictionary = {}

## 末次关键失败对应的框架错误对象。
var last_error: FrameworkError = null
#endregion


#region Public Helpers
## 将全部运行态字段重置为初始空闲值。
func reset() -> void:
	phase = Phase.IDLE
	step_index = -1
	total_steps = 0
	current_step_id = &""
	total_elapsed_ms = 0
	step_metrics_ms.clear()
	last_error = null


## 获取当前阶段对应的枚举大写名称。
func get_phase_name() -> String:
	var names: Array = Phase.keys()
	var idx: int = int(phase)
	return str(names[idx]) if idx >= 0 and idx < names.size() else "UNKNOWN"


## 导出只读结构化诊断字典，供日志输出与运行态排查。
func to_diagnostics() -> Dictionary:
	return {
		"phase": get_phase_name(),
		"step_index": step_index,
		"total_steps": total_steps,
		"current_step_id": String(current_step_id),
		"total_elapsed_ms": total_elapsed_ms,
		"step_metrics_ms": step_metrics_ms.duplicate(true),
		"error_code": last_error.code if last_error != null else "",
		"error_message": last_error.message if last_error != null else "",
	}
#endregion
