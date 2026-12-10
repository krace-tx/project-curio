class_name RouteTable
extends RefCounted

## 游戏业务逻辑路由注册表。
##
## 定位：归属 src/game/router，维护逻辑路由标识到场景寻址键、前置分包组、鉴权守卫与切场过渡方式的纯数据映射。
## 核心流程：在 game/composition 阶段集中注册路由条目 -> 运行期供 GameRouter 查询目标虚拟路径与分包依赖。
## 依赖边界：仅依赖 Addressables、SceneTransitionType 与 Result，严禁静态持有 PackedScene 引用以免锁死按需分包。

#region Constants
## 路由标识为空或寻址目标为空错误码。
const ERR_INVALID_ROUTE: String = "Router.InvalidRoute"
## 请求的逻辑路由标识未注册错误码。
const ERR_ROUTE_NOT_FOUND: String = "Router.RouteNotFound"
## 逻辑寻址键未能解析出有效虚拟路径错误码。
const ERR_ADDRESS_UNRESOLVED: String = "Router.AddressUnresolved"
#endregion

#region Private State
## 已注册的路由定义字典，键为 StringName 路由标识，值为路由元数据字典。
var _routes: Dictionary = {}
#endregion


#region Registration & Lookup
## 注册或更新一条逻辑路由定义。
func register_route(
	route_id: StringName,
	address_or_path: String,
	required_groups: PackedStringArray = PackedStringArray(),
	requires_auth: bool = false,
	transition: int = SceneTransitionType.AUTO
) -> Result:
	var clean_address: String = address_or_path.strip_edges()
	if route_id.is_empty() or clean_address.is_empty():
		return Result.err_code(ERR_INVALID_ROUTE, "Route ID and target address cannot be empty.")
	_routes[route_id] = {
		"route_id": route_id,
		"address": clean_address,
		"required_groups": required_groups,
		"requires_auth": requires_auth,
		"transition": transition,
	}
	return Result.ok()


## 判断指定逻辑路由标识是否已在表中登记。
func has_route(route_id: StringName) -> bool:
	return _routes.has(route_id)


## 查询指定逻辑路由的完整定义字典，未注册时返回错误结果。
func find_route(route_id: StringName) -> Result:
	if not _routes.has(route_id):
		return Result.err_code(ERR_ROUTE_NOT_FOUND, "Route '%s' is not registered." % String(route_id))
	return Result.ok((_routes[route_id] as Dictionary).duplicate(true))


## 将虚拟路径或 Addressables 逻辑寻址键统一解析为实际虚拟路径。
static func resolve_scene_path(address_or_path: String) -> Result:
	var clean: String = address_or_path.strip_edges()
	if clean.is_empty():
		return Result.err_code(ERR_ADDRESS_UNRESOLVED, "Target scene address is empty.")
	if clean.begins_with("res://"):
		return Result.ok(clean)
	var vpath: String = Addressables.resolve_path(StringName(clean))
	if vpath.is_empty():
		return Result.err_code(ERR_ADDRESS_UNRESOLVED, "Unable to resolve scene address: %s" % clean)
	return Result.ok(vpath)


## 返回当前已注册路由总条数。
func size() -> int:
	return _routes.size()


## 清空全部已注册路由定义。
func clear() -> void:
	_routes.clear()
#endregion
