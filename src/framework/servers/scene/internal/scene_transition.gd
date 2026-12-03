class_name SceneTransition
extends RefCounted

## 流式视觉转场与视口净底图融切内核 (Fluid Motion & Clean-Plate Transition Kernel)。[br]
##
## [b]核心设计（第一性原理）：[/b][br]
## 1. [b]双轨过渡覆盖 2D 与 3D[/b]：纯 2D 画布场景采用成对补间（淡入覆盖 / 溶解揭开 / 景深缩放），
##    先卸后载模式或含 [Node3D] 舞台的场景自动启用 [code]Layer = 98[/code] 视口末帧净底图（Clean-Plate）柔和融切，彻底告别黑屏闪烁；[br]
## 2. [b]多根节点视觉树穿透[/b]：递归提取顶层活动 [CanvasItem] 并行补间，结束后无损还原快照属性；[br]
## 3. [b]重入安全的计数防误触护盾[/b]：在 [code]Layer = 105[/code]（低于自定义光标层 [code]120[/code]）通过引用计数拦截快速连点。

#region Constants & State
const DURATION: float = 0.22
const CLEAN_PLATE_LAYER_INDEX: int = 98
const SHIELD_LAYER_INDEX: int = 105

var _host_node: Node
var _clean_plate_layer: CanvasLayer
var _clean_plate_rect: TextureRect
var _shield_layer: CanvasLayer
var _shield: Control
var _shield_depth: int = 0
var _active_tween: Tween = null
#endregion


#region Lifecycle
func _init(host_node: Node) -> void:
	_host_node = host_node
	_build_layers()


func _build_layers() -> void:
	_clean_plate_layer = CanvasLayer.new()
	_clean_plate_layer.layer = CLEAN_PLATE_LAYER_INDEX
	_clean_plate_rect = TextureRect.new()
	_clean_plate_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_clean_plate_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_clean_plate_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_clean_plate_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clean_plate_rect.visible = false
	_clean_plate_layer.add_child(_clean_plate_rect)
	NodeTree.mount_required(_clean_plate_layer, _host_node, "CleanPlateLayer")

	_shield_layer = CanvasLayer.new()
	_shield_layer.layer = SHIELD_LAYER_INDEX
	_shield = Control.new()
	_shield.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shield.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield.visible = false
	_shield_layer.add_child(_shield)
	NodeTree.mount_required(_shield_layer, _host_node, "ShieldLayer")


func dispose() -> void:
	_kill_active_tween()
	clear_clean_plate()
	if is_instance_valid(_clean_plate_layer):
		_clean_plate_layer.queue_free()
	if is_instance_valid(_shield_layer):
		_shield_layer.queue_free()
	_clean_plate_layer = null
	_clean_plate_rect = null
	_shield_layer = null
	_shield = null
	_shield_depth = 0
#endregion


#region Shield & Clean-Plate Primitives
## 引用计数加锁防连点护盾（支持重入嵌套跳转安全配对）。
func acquire_shield() -> void:
	_shield_depth += 1
	_sync_shield_state()


## 引用计数释放防连点护盾。
func release_shield() -> void:
	_shield_depth = maxi(0, _shield_depth - 1)
	_sync_shield_state()


## 零暗场抓拍当前视口已渲染末帧并置顶至 [code]Layer = 98[/code] 托底。
func capture_clean_plate() -> bool:
	if not is_instance_valid(_host_node) or not is_instance_valid(_clean_plate_rect):
		return false
	var tex: ImageTexture = _grab_viewport_snapshot()
	if tex == null:
		return false
	_clean_plate_rect.texture = tex
	_clean_plate_rect.modulate = Color.WHITE
	_clean_plate_rect.visible = true
	return true


## 当前是否持有已激活显示的净底图快照。
func has_clean_plate() -> bool:
	return is_instance_valid(_clean_plate_rect) and _clean_plate_rect.visible and _clean_plate_rect.texture != null


## 立即隐藏并释放净底图纹理显存。
func clear_clean_plate() -> void:
	if is_instance_valid(_clean_plate_rect):
		_clean_plate_rect.visible = false
		_clean_plate_rect.texture = null
		_clean_plate_rect.modulate = Color.WHITE


## 检测指定场景树分支内是否包含可见的 [Node3D] 空间节点（用于自动识别 3D 舞台）。
func contains_3d_world(node: Node) -> bool:
	if not is_instance_valid(node):
		return false
	if node is Node3D:
		return (node as Node3D).visible
	if node is Window:
		return false
	for child: Node in node.get_children():
		if contains_3d_world(child):
			return true
	return false
#endregion


#region Public Transition Execution
## 执行场景流式转场或净底图融切动画。
func play(
	from_node: Node,
	to_node: Node,
	type: int,
	op: String = "replace",
	duration_override: float = -1.0
) -> void:
	var duration: float = duration_override if duration_override >= 0.0 else DURATION
	if type == SceneTransitionType.NONE or duration <= 0.001 or _is_headless():
		clear_clean_plate()
		return
	if not is_instance_valid(_host_node) or not _host_node.is_inside_tree():
		clear_clean_plate()
		return

	if has_clean_plate() or type == SceneTransitionType.CLEAN_PLATE:
		if not has_clean_plate():
			capture_clean_plate()
		await _dissolve_clean_plate(duration)
		return

	var mode: int = _resolve_type(type, op)
	if mode == SceneTransitionType.NONE:
		return

	var from_items: Array[CanvasItem] = _collect_visual_items(from_node)
	var to_items: Array[CanvasItem] = _collect_visual_items(to_node)
	if from_items.is_empty() and to_items.is_empty():
		return

	var from_snaps: Array[Dictionary] = _capture_snapshots(from_items)
	var to_snaps: Array[Dictionary] = _capture_snapshots(to_items)
	var vp_size: Vector2 = _host_node.get_viewport().get_visible_rect().size
	if not vp_size.is_finite() or vp_size.x <= 1.0 or vp_size.y <= 1.0:
		vp_size = Vector2(1920.0, 1080.0)

	acquire_shield()
	match mode:
		SceneTransitionType.CROSS_PUSH:
			await _animate_push(from_items, to_items, duration)
		SceneTransitionType.CROSS_POP:
			await _animate_pop(from_items, duration)
		SceneTransitionType.DEPTH_ZOOM:
			await _animate_zoom(from_items, to_items, vp_size, duration)
	_restore_snapshots(to_snaps)
	_restore_snapshots(from_snaps)
	release_shield()
#endregion


#region Motion & Dissolve Implementations
func _dissolve_clean_plate(duration: float) -> void:
	if not has_clean_plate():
		return
	acquire_shield()
	await _host_node.get_tree().process_frame
	if is_instance_valid(_host_node) and _host_node.is_inside_tree() and is_instance_valid(_clean_plate_rect):
		var tween: Tween = _create_tracked_tween(false)
		tween.tween_property(_clean_plate_rect, ^"modulate:a", 0.0, duration) \
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		await tween.finished
		_clear_tracked_tween(tween)
	clear_clean_plate()
	release_shield()


func _animate_push(from_items: Array[CanvasItem], to_items: Array[CanvasItem], duration: float) -> void:
	for item: CanvasItem in to_items:
		item.modulate.a = 0.001
	await _host_node.get_tree().process_frame
	if not is_instance_valid(_host_node) or not _host_node.is_inside_tree():
		return

	var has_target := false
	var tween: Tween = _create_tracked_tween(true)
	for item: CanvasItem in to_items:
		if is_instance_valid(item):
			item.modulate.a = 0.0
			tween.tween_property(item, ^"modulate:a", 1.0, duration) \
				.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			has_target = true
	for item: CanvasItem in from_items:
		if is_instance_valid(item):
			tween.tween_property(item, ^"modulate:a", 0.0, duration) \
				.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
			has_target = true
	if has_target:
		await tween.finished
	_clear_tracked_tween(tween)


func _animate_pop(from_items: Array[CanvasItem], duration: float) -> void:
	await _host_node.get_tree().process_frame
	if not is_instance_valid(_host_node) or not _host_node.is_inside_tree():
		return

	var has_target := false
	var tween: Tween = _create_tracked_tween(true)
	for item: CanvasItem in from_items:
		if is_instance_valid(item):
			tween.tween_property(item, ^"modulate:a", 0.0, duration * 0.9) \
				.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			has_target = true
	if has_target:
		await tween.finished
	_clear_tracked_tween(tween)


func _animate_zoom(
	from_items: Array[CanvasItem],
	to_items: Array[CanvasItem],
	vp_size: Vector2,
	duration: float
) -> void:
	var center: Vector2 = vp_size * 0.5
	for item: CanvasItem in to_items:
		if item is Control:
			(item as Control).pivot_offset = center
		item.modulate.a = 0.001
	for item: CanvasItem in from_items:
		if item is Control:
			(item as Control).pivot_offset = center

	await _host_node.get_tree().process_frame
	if not is_instance_valid(_host_node) or not _host_node.is_inside_tree():
		return

	var has_target := false
	var tween: Tween = _create_tracked_tween(true)
	for item: CanvasItem in to_items:
		if is_instance_valid(item):
			item.scale = Vector2(0.96, 0.96)
			item.modulate.a = 0.0
			tween.tween_property(item, ^"scale", Vector2.ONE, duration) \
				.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			tween.tween_property(item, ^"modulate:a", 1.0, duration) \
				.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
			has_target = true
	for item: CanvasItem in from_items:
		if is_instance_valid(item):
			item.scale = Vector2.ONE
			item.modulate.a = 1.0
			tween.tween_property(item, ^"scale", Vector2(1.03, 1.03), duration) \
				.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
			tween.tween_property(item, ^"modulate:a", 0.0, duration) \
				.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_QUAD)
			has_target = true
	if has_target:
		await tween.finished
	_clear_tracked_tween(tween)


## 终止上一条活跃转场补间并创建受追踪的新补间实例。
func _create_tracked_tween(parallel: bool) -> Tween:
	_kill_active_tween()
	var tween: Tween = _host_node.create_tween()
	if parallel:
		tween.set_parallel(true)
	_active_tween = tween
	return tween


## 清理并终止指定转场补间引用。
func _clear_tracked_tween(tween: Tween) -> void:
	if tween != null and tween.is_valid():
		tween.kill()
	if _active_tween == tween:
		_active_tween = null


## 强制终止当前进行中的转场补间，防止节点销毁或重入竞争。
func _kill_active_tween() -> void:
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	_active_tween = null
#endregion


#region Private Harvesting & Snapshot Helpers
func _grab_viewport_snapshot() -> ImageTexture:
	if _is_headless():
		var dummy := Image.create_empty(2, 2, false, Image.FORMAT_RGBA8)
		dummy.fill(Color(0.05, 0.06, 0.08, 1.0))
		return ImageTexture.create_from_image(dummy)
	var vp: Viewport = _host_node.get_viewport() if _host_node.is_inside_tree() else null
	var vp_tex: ViewportTexture = vp.get_texture() if vp != null else null
	var img: Image = vp_tex.get_image() if vp_tex != null else null
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


func _collect_visual_items(node: Node) -> Array[CanvasItem]:
	var items: Array[CanvasItem] = []
	if is_instance_valid(node):
		_harvest_canvas_roots(node, items)
	return items


func _harvest_canvas_roots(node: Node, out_items: Array[CanvasItem]) -> void:
	if node is CanvasItem:
		var ci := node as CanvasItem
		if ci.visible:
			out_items.append(ci)
		return
	if node is CanvasLayer and not (node as CanvasLayer).visible:
		return
	if node is Window:
		return
	for child: Node in node.get_children():
		_harvest_canvas_roots(child, out_items)


func _capture_snapshots(items: Array[CanvasItem]) -> Array[Dictionary]:
	var snaps: Array[Dictionary] = []
	snaps.resize(items.size())
	for i in range(items.size()):
		var item: CanvasItem = items[i]
		var snap: Dictionary = {"item": item, "modulate": item.modulate}
		if item is Control:
			var ctrl := item as Control
			snap["scale"] = ctrl.scale
			snap["pivot_offset"] = ctrl.pivot_offset
			snap["position"] = ctrl.position
		elif item is Node2D:
			var n2d := item as Node2D
			snap["scale"] = n2d.scale
			snap["position"] = n2d.position
		snaps[i] = snap
	return snaps


func _restore_snapshots(snaps: Array[Dictionary]) -> void:
	for snap: Dictionary in snaps:
		var item: CanvasItem = snap.get("item") as CanvasItem
		if not is_instance_valid(item):
			continue
		item.modulate = snap["modulate"]
		if item is Control:
			var ctrl := item as Control
			ctrl.scale = snap["scale"]
			ctrl.pivot_offset = snap["pivot_offset"]
			ctrl.position = snap["position"]
		elif item is Node2D:
			var n2d := item as Node2D
			n2d.scale = snap["scale"]
			n2d.position = snap["position"]


func _resolve_type(type: int, op: String) -> int:
	if type != SceneTransitionType.AUTO:
		return type
	match op:
		"push":
			return SceneTransitionType.CROSS_PUSH
		"pop":
			return SceneTransitionType.CROSS_POP
		"replace":
			return SceneTransitionType.DEPTH_ZOOM
		_:
			return SceneTransitionType.CROSS_PUSH


func _sync_shield_state() -> void:
	if is_instance_valid(_shield):
		var active: bool = _shield_depth > 0
		_shield.visible = active
		_shield.mouse_filter = Control.MOUSE_FILTER_STOP if active else Control.MOUSE_FILTER_IGNORE


static func _is_headless() -> bool:
	if DisplayServer.get_name().to_lower() == "headless":
		return true
	var method: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")).to_lower()
	return method == "dummy"
#endregion
