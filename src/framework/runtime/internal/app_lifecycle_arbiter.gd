class_name AppLifecycleArbiter
extends RefCounted

## 应用前后台与窗口失焦三级策略裁决状态机。[br]
##
## [b]定位：[/b]维护操作系统挂起态、窗口焦点态、场景基线策略、运行时系统覆写栈与玩家本地偏好，
## 计算每次状态变迁产生的精确差异快照，并安全接管 [member SceneTree.paused]。[br]
## [b]核心流程：[/b][br]
## 1. 接收 OS 通知、场景策略同步、系统覆写推栈或玩家设置更新；[br]
## 2. 通过 [FocusPausePolicy] 重新裁决逻辑暂停态与音频冻结态，产出差分结果字典；[br]
## 3. 在 [method sync_tree_pause] 中以所有权标记隔离手动暂停菜单，防止切回前台时误解冻。[br]
## [b]依赖边界：[/b]仅依赖 [FocusPausePolicy] 与 Godot 内置类型，供 [App] 独占持有。

#region Read-Only Properties
## 操作系统是否处于强制挂起态
var os_suspended: bool = false
## 桌面窗口当前是否持有系统焦点
var window_focused: bool = true
## 当前是否正处于后台态，即 OS 挂起或窗口失焦任一成立
var in_background: bool = false
## 当前经三级裁决后的游戏逻辑暂停态
var logic_paused: bool = false
## 当前经三级裁决后的系统音频流冻结态
var audio_frozen: bool = false
#endregion

#region Internal State
## 玩家设备本地配置的失焦自动暂停开关
var _user_pause_on_focus_out: bool = true
## 当前栈顶场景声明的默认失焦策略
var _scene_policy: FocusPausePolicy.Mode = FocusPausePolicy.Mode.ALLOW_USER_CONTROL
## 运行时玩法状态机或异步事务注册的命名策略覆写栈，栈顶优先生效
var _system_overrides: Array[Dictionary] = []
## 标记当前 SceneTree.paused 是否由本裁决器主动置位，避免误解冻玩家手动暂停菜单
var _tree_paused_by_lifecycle: bool = false
#endregion


#region Read-Only Queries
## 计算当前生效的系统级失焦策略模式。
func get_effective_policy() -> FocusPausePolicy.Mode:
	if not _system_overrides.is_empty():
		var top_entry: Dictionary = _system_overrides[_system_overrides.size() - 1]
		return int(top_entry.get("mode", FocusPausePolicy.Mode.ALLOW_USER_CONTROL)) as FocusPausePolicy.Mode
	return _scene_policy


## 导出当前前后台裁决诊断快照字典。
func get_diagnostics() -> Dictionary:
	var override_sources: Array[String] = []
	for entry: Dictionary in _system_overrides:
		override_sources.append("%s:%s" % [
			String(entry.get("source", &"")),
			FocusPausePolicy.mode_to_name(int(entry.get("mode", 0)) as FocusPausePolicy.Mode),
		])
	return {
		"os_suspended": os_suspended,
		"window_focused": window_focused,
		"in_background": in_background,
		"logic_paused": logic_paused,
		"audio_frozen": audio_frozen,
		"scene_policy": FocusPausePolicy.mode_to_name(_scene_policy),
		"effective_policy": FocusPausePolicy.mode_to_name(get_effective_policy()),
		"user_pause_on_focus_out": _user_pause_on_focus_out,
		"tree_paused_by_lifecycle": _tree_paused_by_lifecycle,
		"overrides": override_sources,
	}
#endregion


#region State Transitions & Tree Sync
## 更新操作系统级挂起状态并返回本次裁决差异。
func set_os_suspended(suspended: bool) -> Dictionary:
	os_suspended = suspended
	return _evaluate(false)


## 更新桌面窗口焦点状态并返回本次裁决差异。
func set_window_focused(focused: bool) -> Dictionary:
	var focus_changed: bool = (window_focused != focused)
	window_focused = focused
	return _evaluate(focus_changed)


## 更新玩家本地失焦自动暂停偏好并返回本次裁决差异。
func set_user_pause_on_focus_out(enabled: bool) -> Dictionary:
	_user_pause_on_focus_out = enabled
	return _evaluate(false)


## 同步当前栈顶场景声明的默认失焦策略并返回本次裁决差异。
func set_scene_policy(mode: FocusPausePolicy.Mode) -> Dictionary:
	_scene_policy = mode
	return _evaluate(false)


## 推入或刷新指定来源的系统级策略覆写并返回本次裁决差异。
func set_system_override(source: StringName, mode: FocusPausePolicy.Mode) -> Dictionary:
	var key: StringName = source if not source.is_empty() else &"gameplay"
	_remove_override_by_source(key)
	_system_overrides.append({"source": key, "mode": mode})
	return _evaluate(false)


## 移除指定来源的系统级策略覆写并返回本次裁决差异。
func clear_system_override(source: StringName) -> Dictionary:
	var key: StringName = source if not source.is_empty() else &"gameplay"
	_remove_override_by_source(key)
	return _evaluate(false)


## 按裁决结果安全同步 SceneTree.paused，绝不误解冻由业务菜单手动开启的暂停态。
func sync_tree_pause(tree: SceneTree) -> void:
	if tree == null:
		return
	if logic_paused:
		if not tree.paused:
			tree.paused = true
			_tree_paused_by_lifecycle = true
	elif _tree_paused_by_lifecycle:
		_tree_paused_by_lifecycle = false
		tree.paused = false


## 重置全部运行时覆写与所有权标记，供进程关闭或测试隔离使用。
func reset(tree: SceneTree = null) -> void:
	os_suspended = false
	window_focused = true
	_scene_policy = FocusPausePolicy.Mode.ALLOW_USER_CONTROL
	_system_overrides.clear()
	logic_paused = false
	audio_frozen = false
	in_background = false
	if _tree_paused_by_lifecycle and tree != null:
		tree.paused = false
	_tree_paused_by_lifecycle = false
#endregion


#region Internal Evaluation
## 重新计算后台态、逻辑暂停态与音频冻结态并生成状态变化差异字典。
func _evaluate(focus_changed: bool) -> Dictionary:
	var prev_bg: bool = in_background
	var prev_logic: bool = logic_paused
	var prev_audio: bool = audio_frozen
	var policy: FocusPausePolicy.Mode = get_effective_policy()

	in_background = os_suspended or not window_focused
	logic_paused = FocusPausePolicy.resolve_logic_pause(
		os_suspended,
		window_focused,
		policy,
		_user_pause_on_focus_out
	)
	audio_frozen = FocusPausePolicy.resolve_audio_freeze(
		os_suspended,
		window_focused,
		policy
	)

	return {
		"entered_background": not prev_bg and in_background,
		"background_changed": prev_bg != in_background,
		"in_background": in_background,
		"focus_changed": focus_changed,
		"window_focused": window_focused,
		"logic_pause_changed": prev_logic != logic_paused,
		"logic_paused": logic_paused,
		"audio_freeze_changed": prev_audio != audio_frozen,
		"audio_frozen": audio_frozen,
	}


## 从系统覆写栈中移除匹配来源键的既有条目。
func _remove_override_by_source(source: StringName) -> void:
	for i in range(_system_overrides.size() - 1, -1, -1):
		if _system_overrides[i].get("source", &"") == source:
			_system_overrides.remove_at(i)
#endregion
