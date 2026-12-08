class_name InputMapAdapter
extends RefCounted

## 引擎 InputMap 双轨双槽快照与冲突裁决适配器。
##
## 定位：归属 framework/device/input/internal，管理非内置 ui_* 动作的出厂快照、键鼠手柄双轨隔离、冲突裁决与增量补丁序列化。
## 核心流程：initialize 自动快照 project.godot 原生 InputMap 动作 -> bind_chord 同域冲突裁决并回写引擎 -> export_delta_dict 仅导出变更槽位。
## 依赖边界：仅依赖 BaseInputSystem、InputContextType、InputDeviceType、InputChord 与 Result，零业务技能键位硬编码。

const SCHEMA_VERSION: int = 1

var _action_meta: Dictionary = {}
var _default_bindings: Dictionary = {}
var _active_bindings: Dictionary = {}
var _joy_deadzone: float = 0.20


#region Initialization & Baseline Snapshot
## 提取 project.godot 中声明的非 ui_* 动作建立出厂快照并同步回引擎。
func initialize() -> void:
	_snapshot_project_actions()
	_sync_all_to_engine()


## 清空内部持有的全部键位快照字典。
func dispose() -> void:
	_default_bindings.clear()
	_active_bindings.clear()
	_action_meta.clear()


## 注册或更新单个动作的上下文作用域、改键权限与连续轴向标记。
func register_action_meta(
	action: StringName,
	context: int = InputContextType.Context.GAMEPLAY,
	rebindable: bool = true,
	is_axis: bool = false
) -> void:
	_action_meta[action] = {
		"context": context,
		"rebindable": rebindable,
		"is_axis": is_axis,
	}
	if not _default_bindings.has(action):
		if InputMap.has_action(action):
			_snapshot_single_action(action, context, rebindable, is_axis)
		else:
			_default_bindings[action] = _create_empty_slots()
			_active_bindings[action] = _create_empty_slots()
			InputMap.add_action(action, _joy_deadzone)


## 查询指定动作是否受当前适配器托管。
func has_action(action: StringName) -> bool:
	return _active_bindings.has(action)


## 获取全部受托管的动作名称列表。
func get_managed_actions(context_filter: int = -1) -> Array[StringName]:
	var out: Array[StringName] = []
	for k in _active_bindings.keys():
		var act := k as StringName
		if context_filter < 0 or get_action_context(act) == context_filter:
			out.append(act)
	return out


## 获取指定动作所属的输入上下文枚举值。
func get_action_context(action: StringName) -> int:
	if _action_meta.has(action):
		return int(_action_meta[action].get("context", InputContextType.Context.GAMEPLAY))
	return InputContextType.Context.GAMEPLAY


## 判断指定动作是否允许玩家自定义改键。
func is_action_rebindable(action: StringName) -> bool:
	if _action_meta.has(action):
		return bool(_action_meta[action].get("rebindable", true))
	return true


## 判断指定动作是否为豁免组合键修饰锁的连续轴向动作。
func is_axis_action(action: StringName) -> bool:
	if _action_meta.has(action):
		return bool(_action_meta[action].get("is_axis", false))
	return false
#endregion


#region Query & Mutation
## 获取指定动作在特定设备轨道与槽位下的复合键副本。
func get_chord(action: StringName, device_type: int, slot: int = BaseInputSystem.Slot.PRIMARY) -> InputChord:
	if not _active_bindings.has(action):
		return InputChord.empty()
	var slot_key := BaseInputSystem.make_slot_key(device_type, slot)
	var chord: InputChord = _active_bindings[action].get(slot_key, null)
	return chord.duplicate_chord() if chord != null else InputChord.empty()


## 获取指定动作在特定设备轨道下的全部非空复合键列表。
func get_device_chords(action: StringName, device_type: int) -> Array[InputChord]:
	var list: Array[InputChord] = []
	if not _active_bindings.has(action):
		return list
	for slot: int in [BaseInputSystem.Slot.PRIMARY, BaseInputSystem.Slot.SECONDARY]:
		var sk := BaseInputSystem.make_slot_key(device_type, slot)
		var c: InputChord = _active_bindings[action].get(sk, null)
		if c != null and not c.is_empty():
			list.append(c)
	return list


## 获取指定动作在全部设备轨道下的非空复合键列表。
func get_all_chords(action: StringName) -> Array[InputChord]:
	var list: Array[InputChord] = []
	if not _active_bindings.has(action):
		return list
	for sk: String in ["kb_0", "kb_1", "joy_0", "joy_1"]:
		var c: InputChord = _active_bindings[action].get(sk, null)
		if c != null and not c.is_empty():
			list.append(c)
	return list


## 将复合键绑定到目标动作槽位并执行同域冲突裁决。
func bind_chord(
	action: StringName,
	chord: InputChord,
	slot: int = BaseInputSystem.Slot.PRIMARY,
	conflict_policy: int = BaseInputSystem.ConflictPolicy.SWAP
) -> Result:
	if not has_action(action):
		return Result.err_code(BaseInputSystem.ERR_ACTION_NOT_FOUND, "Action '%s' is not registered." % String(action))
	if not is_action_rebindable(action):
		return Result.err_code(BaseInputSystem.ERR_ACTION_LOCKED, "Action '%s' is locked and cannot be rebound." % String(action))
	if chord == null or chord.is_empty():
		return Result.err_code(BaseInputSystem.ERR_INVALID_EVENT, "Cannot bind an empty InputChord to '%s'." % String(action))

	var device_type := chord.get_device_type()
	var target_slot_key := BaseInputSystem.make_slot_key(device_type, slot)
	var new_sig := chord.get_signature()
	var previous_chord: InputChord = _active_bindings[action].get(target_slot_key, InputChord.empty())

	if previous_chord != null and previous_chord.get_signature() == new_sig:
		return Result.ok([action])

	var sibling_slot := BaseInputSystem.Slot.SECONDARY if slot == BaseInputSystem.Slot.PRIMARY else BaseInputSystem.Slot.PRIMARY
	var sibling_key := BaseInputSystem.make_slot_key(device_type, sibling_slot)
	var sibling_chord: InputChord = _active_bindings[action].get(sibling_key, InputChord.empty())
	if sibling_chord != null and sibling_chord.get_signature() == new_sig:
		_active_bindings[action][sibling_key] = previous_chord.duplicate_chord()
		_active_bindings[action][target_slot_key] = chord.duplicate_chord()
		_sync_action_to_engine(action)
		return Result.ok([action])

	var target_ctx := get_action_context(action)
	var conflict_action: StringName = &""
	var conflict_slot_key: String = ""

	if conflict_policy != BaseInputSystem.ConflictPolicy.ALLOW:
		for other_key in _active_bindings.keys():
			var other_act := other_key as StringName
			if other_act == action or get_action_context(other_act) != target_ctx:
				continue
			for s_idx: int in [BaseInputSystem.Slot.PRIMARY, BaseInputSystem.Slot.SECONDARY]:
				var sk := BaseInputSystem.make_slot_key(device_type, s_idx)
				var other_chord: InputChord = _active_bindings[other_act].get(sk, null)
				if other_chord != null and other_chord.get_signature() == new_sig:
					conflict_action = other_act
					conflict_slot_key = sk
					break
			if not conflict_action.is_empty():
				break

	var affected: Array[StringName] = [action]
	if not conflict_action.is_empty():
		match conflict_policy:
			BaseInputSystem.ConflictPolicy.REJECT:
				return Result.err_code(
					BaseInputSystem.ERR_BINDING_CONFLICT,
					"Binding '%s' conflicts with action '%s'." % [new_sig, String(conflict_action)]
				)
			BaseInputSystem.ConflictPolicy.SWAP:
				if not is_action_rebindable(conflict_action):
					return Result.err_code(
						BaseInputSystem.ERR_BINDING_CONFLICT,
						"Binding conflicts with locked system action '%s'." % String(conflict_action)
					)
				_active_bindings[conflict_action][conflict_slot_key] = previous_chord.duplicate_chord()
				_sync_action_to_engine(conflict_action)
				affected.append(conflict_action)
			BaseInputSystem.ConflictPolicy.CLEAR_EXISTING:
				if not is_action_rebindable(conflict_action):
					return Result.err_code(
						BaseInputSystem.ERR_BINDING_CONFLICT,
						"Binding conflicts with locked system action '%s'." % String(conflict_action)
					)
				_active_bindings[conflict_action][conflict_slot_key] = InputChord.empty()
				_sync_action_to_engine(conflict_action)
				affected.append(conflict_action)

	_active_bindings[action][target_slot_key] = chord.duplicate_chord()
	_sync_action_to_engine(action)
	return Result.ok(affected)


## 清空指定动作槽位的按键绑定。
func unbind_slot(action: StringName, device_type: int, slot: int = BaseInputSystem.Slot.PRIMARY) -> Result:
	if not has_action(action):
		return Result.err_code(BaseInputSystem.ERR_ACTION_NOT_FOUND, "Action '%s' is not registered." % String(action))
	if not is_action_rebindable(action):
		return Result.err_code(BaseInputSystem.ERR_ACTION_LOCKED, "Action '%s' is locked." % String(action))
	var sk := BaseInputSystem.make_slot_key(device_type, slot)
	_active_bindings[action][sk] = InputChord.empty()
	_sync_action_to_engine(action)
	return Result.ok([action])


## 恢复出厂默认键位快照。
func reset_to_default(action: StringName = &"", device_type: int = -1) -> Result:
	if not action.is_empty() and not has_action(action):
		return Result.err_code(BaseInputSystem.ERR_ACTION_NOT_FOUND, "Action '%s' is not registered." % String(action))

	var targets: Array[StringName] = []
	if action.is_empty():
		for k in _default_bindings.keys():
			targets.append(k as StringName)
	else:
		targets.append(action)

	var slot_keys := _resolve_slot_keys(device_type)
	for act: StringName in targets:
		var def_slots: Dictionary = _default_bindings[act]
		for sk: String in slot_keys:
			var def_chord: InputChord = def_slots.get(sk, InputChord.empty())
			_active_bindings[act][sk] = def_chord.duplicate_chord()
		_sync_action_to_engine(act)
	return Result.ok(targets)


## 设置统一摇杆死区并同步回引擎 InputMap。
func set_joy_deadzone(deadzone: float) -> void:
	_joy_deadzone = clampf(deadzone, 0.05, 0.90)
	for k in _active_bindings.keys():
		var act := k as StringName
		if InputMap.has_action(act):
			InputMap.action_set_deadzone(act, _joy_deadzone)


## 获取当前手柄摇杆死区。
func get_joy_deadzone() -> float:
	return _joy_deadzone
#endregion


#region Delta Serialization
## 导出与出厂基线不同的增量键位补丁字典。
func export_delta_dict() -> Dictionary:
	var deltas: Dictionary = {}
	for k in _active_bindings.keys():
		var act := k as StringName
		var def_slots: Dictionary = _default_bindings.get(act, {})
		var cur_slots: Dictionary = _active_bindings.get(act, {})
		var act_diff: Dictionary = {}

		for sk: String in ["kb_0", "kb_1", "joy_0", "joy_1"]:
			var def_c: InputChord = def_slots.get(sk, InputChord.empty())
			var cur_c: InputChord = cur_slots.get(sk, InputChord.empty())
			if def_c.get_signature() != cur_c.get_signature():
				act_diff[sk] = cur_c.to_dict()

		if not act_diff.is_empty():
			deltas[String(act)] = act_diff

	return {
		"schema_version": SCHEMA_VERSION,
		"joy_deadzone": _joy_deadzone,
		"deltas": deltas,
	}


## 从增量补丁字典恢复用户自定义键位。
func import_delta_dict(payload: Dictionary) -> Result:
	reset_to_default()
	if payload.is_empty():
		return Result.ok()
	if payload.has("joy_deadzone"):
		set_joy_deadzone(float(payload.get("joy_deadzone", 0.20)))

	var deltas_var: Variant = payload.get("deltas", payload)
	if not (deltas_var is Dictionary):
		return Result.err_code(BaseInputSystem.ERR_DESERIALIZE_FAILED, "Invalid input bindings delta dictionary.")

	var deltas := deltas_var as Dictionary
	for act_str in deltas.keys():
		var act := StringName(str(act_str))
		if not has_action(act) or not is_action_rebindable(act):
			continue
		var slot_map_var: Variant = deltas[act_str]
		if not (slot_map_var is Dictionary):
			continue
		var slot_map := slot_map_var as Dictionary
		for sk: String in ["kb_0", "kb_1", "joy_0", "joy_1"]:
			if slot_map.has(sk) and slot_map[sk] is Dictionary:
				_active_bindings[act][sk] = InputChord.from_dict(slot_map[sk] as Dictionary)
		_sync_action_to_engine(act)
	return Result.ok()
#endregion


#region Internal Project Snapshot & Engine Sync
func _snapshot_project_actions() -> void:
	for raw_act in InputMap.get_actions():
		var act := raw_act as StringName
		if String(act).begins_with("ui_") or _default_bindings.has(act):
			continue
		_snapshot_single_action(act, InputContextType.Context.GAMEPLAY, true, false)


func _snapshot_single_action(
	act: StringName,
	context: int,
	rebindable: bool,
	is_axis: bool
) -> void:
	var kb_list: Array[InputChord] = []
	var joy_list: Array[InputChord] = []
	for ev: InputEvent in InputMap.action_get_events(act):
		var c := InputChord.from_event(ev)
		if c.is_empty():
			continue
		if c.get_device_type() == InputDeviceType.Type.JOYPAD:
			if joy_list.size() < 2:
				joy_list.append(c)
		elif kb_list.size() < 2:
			kb_list.append(c)

	_action_meta[act] = {
		"context": context,
		"rebindable": rebindable,
		"is_axis": is_axis,
	}
	var kb_0 := kb_list[0] if kb_list.size() > 0 else InputChord.empty()
	var kb_1 := kb_list[1] if kb_list.size() > 1 else InputChord.empty()
	var joy_0 := joy_list[0] if joy_list.size() > 0 else InputChord.empty()
	var joy_1 := joy_list[1] if joy_list.size() > 1 else InputChord.empty()

	_default_bindings[act] = {
		"kb_0": kb_0.duplicate_chord(),
		"kb_1": kb_1.duplicate_chord(),
		"joy_0": joy_0.duplicate_chord(),
		"joy_1": joy_1.duplicate_chord(),
	}
	_active_bindings[act] = {
		"kb_0": kb_0.duplicate_chord(),
		"kb_1": kb_1.duplicate_chord(),
		"joy_0": joy_0.duplicate_chord(),
		"joy_1": joy_1.duplicate_chord(),
	}


func _sync_all_to_engine() -> void:
	for k in _active_bindings.keys():
		_sync_action_to_engine(k as StringName)


func _sync_action_to_engine(action: StringName) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, _joy_deadzone)
	if Input.is_action_pressed(action):
		Input.action_release(action)
	InputMap.action_erase_events(action)
	InputMap.action_set_deadzone(action, _joy_deadzone)

	if not _active_bindings.has(action):
		return
	var slots: Dictionary = _active_bindings[action]
	for sk: String in ["kb_0", "kb_1", "joy_0", "joy_1"]:
		var chord: InputChord = slots.get(sk, null)
		if chord == null or chord.is_empty():
			continue
		if chord.get_device_type() == InputDeviceType.Type.JOYPAD and chord.is_chord():
			continue
		var godot_ev := chord.to_godot_input_event()
		if godot_ev != null:
			InputMap.action_add_event(action, godot_ev)


static func _create_empty_slots() -> Dictionary:
	return {
		"kb_0": InputChord.empty(),
		"kb_1": InputChord.empty(),
		"joy_0": InputChord.empty(),
		"joy_1": InputChord.empty(),
	}


static func _resolve_slot_keys(device_type: int) -> Array[String]:
	if device_type == InputDeviceType.Type.KEYBOARD_MOUSE:
		return ["kb_0", "kb_1"]
	if device_type == InputDeviceType.Type.JOYPAD:
		return ["joy_0", "joy_1"]
	return ["kb_0", "kb_1", "joy_0", "joy_1"]
#endregion
