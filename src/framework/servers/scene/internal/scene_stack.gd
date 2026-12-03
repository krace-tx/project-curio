class_name SceneStack
extends RefCounted

## 场景栈存储、隐身挂载（Cloak）与休眠显隐快照隔离内核（私有实现）。[br]
##
## [b]核心职责：[/b][br]
## 1. 维护线性唯一路径场景栈（[code]_stack[/code]）及每帧绑定的入参与资产租约清单；[br]
## 2. 提供 [method mount_cloaked] / [method uncloak_entry]，根治新场景异步 [code]_on_enter[/code] 期间未转场画面提前裸露闪烁的缺陷；[br]
## 3. 提供 [method sleep_entry] / [method wake_entry] 无损显隐快照隔离，100% 保护场景内部默认隐藏子节点不被唤醒误开。

#region Constants & State
const MAX_DEPTH: int = 8

var _host_node: Node
var _host: Node
var _stack: Array[Dictionary] = []
var _hook_depth: int = 0
#endregion


#region Lifecycle
func _init(host_node: Node) -> void:
	_host_node = host_node
	_host = Node.new()
	NodeTree.mount_required(_host, _host_node, "SceneHost")


func dispose() -> void:
	for i in range(_stack.size() - 1, -1, -1):
		var scene: BaseScene = _stack[i].get("scene") as BaseScene
		if is_instance_valid(scene):
			scene.cancel_tasks("SceneStack disposed.")
			scene.queue_free()
	_stack.clear()
	if is_instance_valid(_host):
		_host.queue_free()
	_host = null
#endregion


#region Stack Queries & Mutation
func host() -> Node:
	return _host


func current() -> BaseScene:
	if _stack.is_empty():
		return null
	return _stack.back().get("scene") as BaseScene


func current_path() -> String:
	if _stack.is_empty():
		return ""
	return String(_stack.back().get("path", ""))


func depth() -> int:
	return _stack.size()


func is_empty() -> bool:
	return _stack.is_empty()


func top_entry() -> Dictionary:
	return _stack.back() if not _stack.is_empty() else {}


func entry_at(idx: int) -> Dictionary:
	if idx < 0 or idx >= _stack.size():
		return {}
	return _stack[idx]


func has_entry(entry: Dictionary) -> bool:
	return _stack.has(entry)


func index_of(path: String) -> int:
	if path.is_empty():
		return -1
	for i in range(_stack.size()):
		if String(_stack[i].get("path", "")) == path:
			return i
	return -1


func make_entry(
	path: String,
	scene: BaseScene,
	params: BaseParams,
	leased_assets: Array[String],
	leased_shader_scopes: Array[StringName] = [],
	temp_shader_scope: StringName = &""
) -> Dictionary:
	return {
		"path": path,
		"scene": scene,
		"params": params,
		"leased_assets": leased_assets,
		"leased_shader_scopes": leased_shader_scopes,
		"temp_shader_scope": temp_shader_scope,
		"hidden_nodes": [] as Array[Node],
		"cloaked_nodes": [] as Array[Node],
	}


func push_entry(entry: Dictionary) -> void:
	_stack.append(entry)


func pop_entry() -> Dictionary:
	return _stack.pop_back() if not _stack.is_empty() else {}
#endregion


#region Lifecycle Hook Reentrancy Tracking
func enter_hook() -> void:
	_hook_depth += 1


func exit_hook() -> void:
	_hook_depth = maxi(0, _hook_depth - 1)


func is_in_lifecycle_hook() -> bool:
	return _hook_depth > 0
#endregion


#region Cloaking & Sleep/Wake Visibility Snapshots
## 以隐身态挂载新场景入树：保持 [code]PROCESS_MODE_INHERIT[/code] 供 [code]_on_enter[/code] 正常排版与协程等待，但隐藏顶层视觉根防裸露闪烁。
func mount_cloaked(entry: Dictionary) -> Result:
	var scene: BaseScene = entry.get("scene") as BaseScene
	if not is_instance_valid(scene):
		return Result.err_code("Scene.InvalidScene", "Cannot mount invalid BaseScene.")

	var cloaked: Array[Node] = []
	_snapshot_and_hide_branch(scene, cloaked)
	var mount_res: Result = NodeTree.mount(scene, _host)
	if mount_res.is_err():
		NodeTree.safe_free(scene)
		return mount_res

	scene.process_mode = Node.PROCESS_MODE_INHERIT
	_snapshot_and_hide_branch(scene, cloaked)
	entry["cloaked_nodes"] = cloaked
	return Result.ok()


## 解除新场景的隐身保护，按初始可见性快照精准恢复可视分支（在 Stage 4 揭幕首帧调用）。
func uncloak_entry(entry: Dictionary) -> void:
	if entry.is_empty():
		return
	var scene: BaseScene = entry.get("scene") as BaseScene
	if is_instance_valid(scene):
		scene.process_mode = Node.PROCESS_MODE_INHERIT
	var cloaked: Array = entry.get("cloaked_nodes", [])
	for n: Variant in cloaked:
		if is_instance_valid(n):
			_set_single_node_visible(n as Node, true)
	cloaked.clear()


## 将栈底场景置入热休眠态：冻结帧步进并隐藏原本可见的顶层视觉节点。
func sleep_entry(entry: Dictionary) -> void:
	if entry.is_empty():
		return
	var scene: BaseScene = entry.get("scene") as BaseScene
	if not is_instance_valid(scene):
		return
	scene.process_mode = Node.PROCESS_MODE_DISABLED
	var hidden_nodes: Array[Node] = []
	_snapshot_and_hide_branch(scene, hidden_nodes)
	entry["hidden_nodes"] = hidden_nodes


## 唤醒栈底休眠场景：恢复帧步进并还原休眠前可见的顶层视觉节点。
func wake_entry(entry: Dictionary) -> void:
	if entry.is_empty():
		return
	var scene: BaseScene = entry.get("scene") as BaseScene
	if not is_instance_valid(scene):
		return
	scene.process_mode = Node.PROCESS_MODE_INHERIT
	var hidden_nodes: Array = entry.get("hidden_nodes", [])
	for n: Variant in hidden_nodes:
		if is_instance_valid(n):
			_set_single_node_visible(n as Node, true)
	hidden_nodes.clear()


func _snapshot_and_hide_branch(node: Node, out_hidden: Array[Node]) -> void:
	if node is CanvasItem:
		var ci := node as CanvasItem
		if ci.visible:
			ci.visible = false
			if not out_hidden.has(ci):
				out_hidden.append(ci)
		return
	if node is Node3D:
		var n3d := node as Node3D
		if n3d.visible:
			n3d.visible = false
			if not out_hidden.has(n3d):
				out_hidden.append(n3d)
		return
	if node is CanvasLayer:
		var cl := node as CanvasLayer
		if cl.visible:
			cl.visible = false
			if not out_hidden.has(cl):
				out_hidden.append(cl)
		return
	if node is Window:
		var win := node as Window
		if win.visible:
			win.visible = false
			if not out_hidden.has(win):
				out_hidden.append(win)
		return

	for child: Node in node.get_children():
		_snapshot_and_hide_branch(child, out_hidden)


func _set_single_node_visible(node: Node, on: bool) -> void:
	if node is CanvasItem:
		(node as CanvasItem).visible = on
	elif node is Node3D:
		(node as Node3D).visible = on
	elif node is CanvasLayer:
		(node as CanvasLayer).visible = on
	elif node is Window:
		(node as Window).visible = on
#endregion
