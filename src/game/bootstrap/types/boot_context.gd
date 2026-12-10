class_name BootContext
extends RefCounted

## 冷启动流水线共享工作台上下文。
##
## 定位：在冷启动各步骤之间传递配置对象、取消令牌、本地补丁挂载事实、口令提供器与首屏路由覆写。
## 核心流程：由 BootPipeline 创建并在整条冷启管线内按序透传给每个 BaseBootStep。
## 依赖边界：归属 src/game/bootstrap/types，仅引用本目录配置与框架 L0 基础契约。

#region Configuration & Control
## 应用本体冷启动配置资源。
var boot_config: BootConfig = null

## 当前部署档位对应的运维环境档案资源。
var env_config: AppEnvConfig = null

## 本次冷启动流程绑定的协作式取消令牌。
var cancel_token: CancellationToken = null

## 运行时核心存档口令提供回调，签名为 func(env_config: AppEnvConfig) -> String。
var save_passphrase_provider: Callable = Callable()
#endregion


#region Runtime Outputs & Overrides
## 运行期动态覆写的首屏场景路径，非空时优先于 boot_config.entry_scene_path。
var entry_scene_path: String = ""

## 移交首屏时附加的强类型路由参数契约。
var entry_params: BaseParams = null

## 本次冷启动是否触发过看门狗自动回滚至上一健康热更新清单。
var patch_rolled_back: bool = false

## 本次冷启动阶段已完成预挂载的本地分包标识列表。
var patch_mounted_packs: PackedStringArray = PackedStringArray()
#endregion


#region Public Queries
## 解析最终应移交的首屏场景路径，按运行期覆写、BootConfig 路径、清单默认路径优先级依次读取并支持寻址键解析。
func resolve_entry_scene_path() -> String:
	var candidate: String = entry_scene_path.strip_edges()
	if candidate.is_empty() and boot_config != null:
		candidate = boot_config.resolve_configured_entry_path()
	if candidate.is_empty() or candidate.begins_with("res://"):
		return candidate
	var resolved_vpath: String = Addressables.resolve_path(StringName(candidate))
	return resolved_vpath if not resolved_vpath.is_empty() else candidate


## 解析最终移交首屏时采用的场景过渡方式。
func resolve_entry_transition() -> int:
	if boot_config != null:
		return int(boot_config.entry_transition)
	return SceneTransitionType.CLEAN_PLATE


## 判断本次冷启动上下文是否已被外部取消。
func is_cancelled() -> bool:
	return cancel_token != null and cancel_token.is_cancelled()
#endregion
