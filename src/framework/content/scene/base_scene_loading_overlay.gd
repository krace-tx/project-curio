class_name BaseSceneLoadingOverlay
extends Control

## 按需瞬态挂载的场景加载进度遮罩抽象基类，归属 [code]src/framework/content/scene/[/code]。[br]
##
## [b]架构边界与生命周期契约：[/b][br]
## 1. [b]零全局常驻[/b]：框架平时不挂载任何常驻 Loading 节点；仅在大关卡通过 [SceneNavOptions] 传入本类实例或预制体路径时按需挂载；[br]
## 2. [b]框架闭环即焚托管[/b]：由场景管线临时挂载至独立顶层画布（[code]Layer = 102[/code]），在 [method close_overlay] 完成或异常中断后自动 [code]queue_free()[/code]；[br]
## 3. [b]零业务耦合[/b]：本基类不包含任何具体美术贴图或业务文案，具体视觉组件由上层通用 UI 模块继承实现。

#region Exports
@export_group("Overlay Timing")
## 遮罩超时显影时的渐入时长（秒）
@export var fade_in_sec: float = 0.14
## 目标场景就绪后遮罩揭幕渐隐时长（秒）
@export var fade_out_sec: float = 0.20
#endregion

#region Lifecycle & Framework Entrypoints
## 由场景管线在跨过防闪延迟阈值后调用：铺满全屏、触发子类 [method _on_overlay_open] 并渐入显影。
func open_overlay(ctx: SceneTransitionContext, params: BaseParams = null) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = true
	_on_overlay_open(ctx, params)

	if not is_inside_tree() or fade_in_sec <= 0.001 or _is_headless():
		modulate.a = 1.0
		return

	modulate.a = 0.0
	var tween: Tween = create_tween()
	tween.tween_property(self, ^"modulate:a", 1.0, fade_in_sec) \
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	await tween.finished


## 由场景管线按帧推送单调递增的四段式加权进度。
func update_progress(ratio: float, phase: int, hint_key: StringName = &"") -> void:
	_on_overlay_progress(clampf(ratio, 0.0, 1.0), phase, hint_key)


## 由场景管线在目标新场景首帧就绪且满足最短驻留时间后调用：平滑淡出揭幕。
func close_overlay() -> void:
	_on_overlay_close()
	if not is_inside_tree() or fade_out_sec <= 0.001 or _is_headless():
		modulate.a = 0.0
		visible = false
		return

	var tween: Tween = create_tween()
	tween.tween_property(self, ^"modulate:a", 0.0, fade_out_sec) \
		.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
	await tween.finished
	if is_instance_valid(self):
		visible = false
#endregion

#region Subclass Virtual Hooks
## 子类重写：初始化标题、背景插画或重置进度条初始状态。
func _on_overlay_open(_ctx: SceneTransitionContext, _params: BaseParams = null) -> void:
	pass


## 子类重写：更新进度条比例（[code]0.0 ~ 1.0[/code]）、当前阶段枚举（[SceneLoadPhase]）及可选子步骤提示键。
func _on_overlay_progress(_ratio: float, _phase: int, _hint_key: StringName = &"") -> void:
	pass


## 子类重写：遮罩开始渐隐退场前的收尾钩子。
func _on_overlay_close() -> void:
	pass
#endregion

#region Internal
static func _is_headless() -> bool:
	return DisplayServer.get_name().to_lower() == "headless"
#endregion
