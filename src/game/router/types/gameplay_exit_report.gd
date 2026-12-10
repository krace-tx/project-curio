class_name GameplayExitReport
extends BaseParams

## 局内玩法纯数据结算与退局报告契约。
##
## 定位：归属 src/game/router/types，承载局内舞台结束时向局外回传的结算摘要与返回路由指令。
## 核心流程：由 BaseGameplayStage 在通关、失败或主动退出时生成 -> 交由 GameRouter 分发至业务服务落盘 -> 切回局外并解挂按需分包。
## 依赖边界：仅继承框架 BaseParams，零场景节点或业务服务耦合。

#region Outcome Constants
## 对局正常完成通关结果标识。
const OUTCOME_COMPLETED: StringName = &"completed"
## 对局失败结束结果标识。
const OUTCOME_FAILED: StringName = &"failed"
## 玩家主动中止退局结果标识。
const OUTCOME_ABORTED: StringName = &"aborted"
#endregion

#region Public Properties
## 产生本结算报告的局内玩法模式标识。
var mode_id: StringName = &""

## 本局结束状态标识。
var outcome: StringName = OUTCOME_COMPLETED

## 覆写指定的退局目标局外路由标识，留空时回退至开局单声明的返回路由。
var return_route_id: StringName = &""

## 本局实际持续耗时毫秒数。
var duration_msec: int = 0

## 供全局业务服务消费的纯数据结算摘要字典。
var summary: Dictionary = {}
#endregion


#region Queries & Factory Builders
## 判断本局是否以正常完成状态结束。
func is_completed() -> bool:
	return outcome == OUTCOME_COMPLETED


## 快速构造通关完成态结算报告。
static func completed(
	p_mode_id: StringName,
	p_summary: Dictionary = {},
	p_return_route_id: StringName = &""
) -> GameplayExitReport:
	var report := GameplayExitReport.new()
	report.mode_id = p_mode_id
	report.outcome = OUTCOME_COMPLETED
	report.summary = p_summary.duplicate(true)
	report.return_route_id = p_return_route_id
	return report


## 快速构造主动中止退局报告。
static func aborted(
	p_mode_id: StringName,
	p_return_route_id: StringName = &""
) -> GameplayExitReport:
	var report := GameplayExitReport.new()
	report.mode_id = p_mode_id
	report.outcome = OUTCOME_ABORTED
	report.return_route_id = p_return_route_id
	return report
#endregion
