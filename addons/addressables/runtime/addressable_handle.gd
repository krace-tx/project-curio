@tool
class_name AddressableHandle
extends RefCounted

## 寻址资产异步引用计数句柄，对标 Unity AsyncOperationHandle。
##
## 定位：持有单次寻址加载获得的资源强引用与所属分包组标识，提供幂等释放与宿主节点退树自动释放。
## 核心流程：由 Addressables.load_async 创建并递增计数 -> bind_to 绑定节点生命周期 -> release 递减计数。
## 依赖边界：归属 addons/addressables/runtime，通过注入释放回调解耦具体运行时管理器。

#region Private State
## 归一化逻辑寻址键。
var _key: StringName = &""

## 解析后的物理虚拟路径。
var _virtual_path: String = ""

## 资产归属的分包组标识。
var _group_id: StringName = &"base"

## 加载成功持有的资源实例引用。
var _asset: Resource = null

## 加载失败时的错误原因文本，成功时为空字符串。
var _error: String = ""

## 当前句柄是否已执行过释放，保障多次调用幂等。
var _released: bool = false

## 是否已挂载至某个宿主节点的退树信号。
var _bound_to_node: bool = false

## 释放时触发的内部回收回调。
var _release_cb: Callable = Callable()
#endregion


#region Setup
## 初始化成功状态的引用计数句柄。
static func create_ok(
	key: StringName,
	vpath: String,
	group_id: StringName,
	asset: Resource,
	release_cb: Callable
) -> AddressableHandle:
	var h: AddressableHandle = AddressableHandle.new()
	h._key = key
	h._virtual_path = vpath
	h._group_id = group_id
	h._asset = asset
	h._release_cb = release_cb
	return h


## 初始化失败状态的空句柄。
static func create_err(key: StringName, err_msg: String) -> AddressableHandle:
	var h: AddressableHandle = AddressableHandle.new()
	h._key = key
	h._error = err_msg
	h._released = true
	return h
#endregion


#region Public API
## 返回当前句柄对应的逻辑寻址键。
func get_key() -> StringName:
	return _key


## 返回当前句柄解析的物理虚拟路径。
func get_path() -> String:
	return _virtual_path


## 返回当前资产归属的分包组标识。
func get_group_id() -> StringName:
	return _group_id


## 判断句柄是否加载成功且尚未被释放。
func is_valid() -> bool:
	return not _released and _asset != null and _error.is_empty()


## 读取句柄持有的资源实例，已释放或失败时返回 null。
func get_asset() -> Resource:
	return _asset if not _released else null


## 读取加载失败错误信息，成功时返回空字符串。
func get_error() -> String:
	return _error


## 将句柄生命周期绑定至指定场景节点，节点退出场景树时自动触发幂等释放。
func bind_to(owner_node: Node) -> AddressableHandle:
	if owner_node == null or _released or _bound_to_node:
		return self
	_bound_to_node = true
	owner_node.tree_exited.connect(release, CONNECT_ONE_SHOT)
	return self


## 幂等释放当前句柄持有的资源引用并通知运行时递减分包与资产计数。
func release() -> void:
	if _released:
		return
	_released = true
	var path_copy: String = _virtual_path
	var group_copy: StringName = _group_id
	_asset = null
	if _release_cb.is_valid():
		_release_cb.call(path_copy, group_copy)
#endregion
