@tool
class_name AddressableRef
extends Resource

## 检视器弱寻址资产引用资源，对标 Unity AssetReference。
##
## 定位：在节点或配置资源中仅序列化逻辑寻址键与兜底 UID 字符串，彻底阻断跨包 preload 硬引用链。
## 核心流程：面板选定逻辑键 -> 运行期调用 load_async 或 instantiate_async 触发按需挂载与引用计数加载。
## 依赖边界：归属 addons/addressables/schema，通过 Addressables 门面完成异步解析。

#region Exports
## 目标资产的逻辑寻址键。
@export var address_key: StringName = &""

## 目标资产的引擎原生 UID 兜底字符串。
@export var fallback_uid: String = ""
#endregion


#region Runtime Convenience API
## 判断当前弱引用是否已配置非空寻址目标。
func is_assigned() -> bool:
	return not address_key.is_empty() or not fallback_uid.is_empty()


## 解析当前优先使用的寻址查询键。
func resolve_query_key() -> StringName:
	if not address_key.is_empty():
		return address_key
	return StringName(fallback_uid)


## 异步加载引用目标并返回绑定宿主生命周期的引用计数句柄。
func load_async(bind_owner: Node = null) -> AddressableHandle:
	return await Addressables.load_async(resolve_query_key(), bind_owner)


## 异步加载 PackedScene 引用目标并直接实例化挂载至指定父节点，节点退树时自动释放句柄。
func instantiate_async(parent: Node = null) -> Node:
	return await Addressables.instantiate_async(resolve_query_key(), parent)
#endregion
