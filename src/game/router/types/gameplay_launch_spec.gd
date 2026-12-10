class_name GameplayLaunchSpec
extends BaseParams

## 局内玩法纯数据开局单契约。
##
## 定位：归属 src/game/router/types，作为局外场景发起对局、断线重连直进与编辑器 F6 单局直跑的唯一输入凭证。
## 核心流程：由局外服务烘焙快照生成 -> 交由 GameRouter 按单挂载分包并切入舞台 -> 由 BaseGameplayStage 在 _on_enter 消费。
## 依赖边界：仅继承框架 BaseParams 并依赖 Result，零场景节点或具体业务服务引用。

#region Constants
## 开局单缺少必填模式标识或舞台寻址键错误码。
const ERR_INVALID_SPEC: String = "Router.InvalidLaunchSpec"
#endregion

#region Public Properties
## 目标局内玩法模式唯一标识。
var mode_id: StringName = &""

## 目标局内舞台场景的 Addressables 逻辑寻址键或虚拟路径。
var stage_address: String = ""

## 对局结束后默认切回的局外逻辑路由标识。
var return_route_id: StringName = &""

## 进入该局前必须确保挂载就绪的按需分包组标识列表。
var required_groups: PackedStringArray = PackedStringArray()

## 本局确定性随机或推演种子值。
var random_seed: int = 0

## 局外烘焙传入的纯数据扩展载荷字典。
var payload: Dictionary = {}
#endregion


#region Validation & Builders
## 校验开局单必填字段是否完备。
func validate() -> Result:
	if mode_id.is_empty():
		return Result.err_code(ERR_INVALID_SPEC, "GameplayLaunchSpec.mode_id cannot be empty.")
	if stage_address.strip_edges().is_empty():
		return Result.err_code(ERR_INVALID_SPEC, "GameplayLaunchSpec.stage_address cannot be empty.")
	return Result.ok()


## 写入单个扩展载荷键值并返回自身实例以支持链式构建。
func with_payload(key: String, value: Variant) -> GameplayLaunchSpec:
	if not key.is_empty():
		payload[key] = value
	return self
#endregion
