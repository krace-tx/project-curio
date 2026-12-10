@abstract
class_name BaseBootStep
extends RefCounted

## 冷启动可插拔步骤抽象契约基类。
##
## 定位：定义冷启流水线单个执行单元的唯一标识、关键级别与异步执行入口。
## 核心流程：由 BootPipeline 按序调用 execute_async，并据 is_critical 裁决失败熔断或告警降级。
## 依赖边界：归属 src/game/bootstrap/types，仅依赖 BootContext 与框架 Result 契约。


#region Step Contract
## 返回本步骤全局唯一标识，用于耗时统计、日志追踪与重复注册去重。
@abstract
func get_step_id() -> StringName


## 声明本步骤失败时是否熔断冷启动；返回 false 时记录告警并继续后续步骤。
func is_critical() -> bool:
	return true


## 异步执行本步骤装配逻辑并返回执行结果。
@abstract
func execute_async(ctx: BootContext) -> Result
#endregion
