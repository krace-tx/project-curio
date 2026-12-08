@abstract
class_name BaseInputSystem
extends Node

## 输入设备路由、双轨键位映射与交互式改键公开门面契约。
##
## 定位：归属 framework/device/input，提供与具体游戏品类解耦的输入上下文栈门控、键鼠手柄双轨双槽改键与增量补丁持久化契约。
## 核心流程：自动快照 project.godot 原生 InputMap 或由业务层注册动作 -> 按上下文栈与组合键消费裁决输入 -> 导出差异补丁。
## 依赖边界：仅依赖 InputDeviceType、InputContextType、InputChord、InputGlyphInfo 与 Result。

#region Signals
## 当前活跃输入设备大类或手柄硬件品牌发生切换时触发。
@warning_ignore("unused_signal")
signal device_changed(device_type: int, joy_brand: int)
## 某个动作的键位映射发生修改或重置时触发。
@warning_ignore("unused_signal")
signal bindings_changed(action: StringName)
## 交互式按键录制正式开始时触发。
@warning_ignore("unused_signal")
signal rebind_started(action: StringName, device_type: int, slot: int)
## 交互式录制中按住候选修饰键等待主键时触发。
@warning_ignore("unused_signal")
signal rebind_preview(preview_glyph: InputGlyphInfo)
## 交互式按键录制完成、取消或超时结束时触发。
@warning_ignore("unused_signal")
signal rebind_completed(action: StringName, result: Result)
#endregion

#region Enums & Error Codes
## 单设备轨道下的主副键位绑定槽位枚举。
enum Slot {
	PRIMARY = 0,
	SECONDARY = 1,
}

## 同上下文同设备轨道改键冲突裁决策略枚举。
enum ConflictPolicy {
	SWAP = 0,
	REJECT = 1,
	CLEAR_EXISTING = 2,
	ALLOW = 3,
}

## 指定动作未注册错误码。
const ERR_ACTION_NOT_FOUND: String = "Input.ActionNotFound"
## 指定动作被锁定禁止改键错误码。
const ERR_ACTION_LOCKED: String = "Input.ActionLocked"
## 传入的输入事件或复合键为空或轨道不匹配错误码。
const ERR_INVALID_EVENT: String = "Input.InvalidEvent"
## 改键与同作用域其它动作冲突错误码。
const ERR_BINDING_CONFLICT: String = "Input.BindingConflict"
## 已有交互式录制会话正在进行错误码。
const ERR_REBIND_BUSY: String = "Input.RebindBusy"
## 玩家或外部主动取消改键录制错误码。
const ERR_REBIND_CANCELED: String = "Input.RebindCanceled"
## 交互式按键录制等待超时错误码。
const ERR_REBIND_TIMEOUT: String = "Input.RebindTimeout"
## 反序列化用户键位增量字典失败错误码。
const ERR_DESERIALIZE_FAILED: String = "Input.DeserializeFailed"


## 合成持久化与内部索引使用的复合槽位键名。
static func make_slot_key(device_type: int, slot: int) -> String:
	var prefix := "joy" if device_type == InputDeviceType.Type.JOYPAD else "kb"
	return "%s_%d" % [prefix, slot]
#endregion

#region Public State
## 当前激活的输入设备大类。
var current_device: int = InputDeviceType.Type.KEYBOARD_MOUSE
## 当前连接或最近活跃的手柄硬件品牌。
var current_joy_brand: int = InputDeviceType.JoyBrand.XBOX
## 最近发生交互的手柄设备索引。
var active_joy_id: int = 0
## 局内玩法输入总开关。
var gameplay_input_enabled: bool = true
#endregion


#region Gameplay & Action Polling APIs
## 获取四向合成的归一化移动向量并自动豁免修饰键锁。
@abstract
func get_vector(
	negative_x: StringName,
	positive_x: StringName,
	negative_y: StringName,
	positive_y: StringName,
	deadzone: float = -1.0
) -> Vector2


## 查询指定动作当前是否处于按住状态。
@abstract
func is_action_pressed(action: StringName) -> bool


## 查询指定动作是否在当前帧刚刚按下。
@abstract
func is_action_just_pressed(action: StringName) -> bool


## 查询指定动作是否在当前帧刚刚松开。
@abstract
func is_action_just_released(action: StringName) -> bool


## 获取指定动作在当前帧的连续输入强度。
@abstract
func get_action_strength(action: StringName) -> float
#endregion


#region Input Context & State Management
## 设置局内玩法输入总开关。
@abstract
func set_gameplay_input_enabled(enabled: bool) -> void


## 压入输入上下文作用域。
@abstract
func push_context(context: int) -> void


## 弹出输入上下文作用域。
@abstract
func pop_context(context: int) -> void


## 获取当前处于栈顶的生效上下文。
@abstract
func get_active_context() -> int


## 强制释放全部受管动作的按压状态并清空残留缓存。
@abstract
func flush_all_states() -> void


## 注册或更新业务自定义动作的上下文、改键权限与轴向属性。
@abstract
func register_action(
	action: StringName,
	context: int = InputContextType.Context.GAMEPLAY,
	rebindable: bool = true,
	is_axis: bool = false
) -> void
#endregion


#region Keybinding & Interactive Capture APIs
## 启动异步交互式按键录制并完成冲突裁决。
@abstract
func rebind_interactive_async(
	action: StringName,
	device_type: int,
	slot: int = Slot.PRIMARY,
	conflict_policy: int = ConflictPolicy.SWAP,
	timeout_sec: float = 5.0
) -> Result


## 取消当前正在进行的交互式按键录制。
@abstract
func cancel_rebind() -> void


## 查询当前是否正处于交互式按键录制等待状态。
@abstract
func is_rebinding() -> bool


## 将指定复合键绑定至目标动作槽位。
@abstract
func bind_chord(
	action: StringName,
	chord: InputChord,
	slot: int = Slot.PRIMARY,
	conflict_policy: int = ConflictPolicy.SWAP
) -> Result


## 将单个输入事件绑定至目标动作槽位。
@abstract
func bind_event(
	action: StringName,
	event: InputEvent,
	slot: int = Slot.PRIMARY,
	conflict_policy: int = ConflictPolicy.SWAP
) -> Result


## 清空指定动作在特定设备与槽位下的按键绑定。
@abstract
func unbind_slot(action: StringName, device_type: int, slot: int = Slot.PRIMARY) -> Result


## 恢复出厂默认键位映射。
@abstract
func reset_to_default(action: StringName = &"", device_type: int = -1) -> Result
#endregion


#region Glyph Prompts, Deadzone & Persistence APIs
## 获取指定动作在当前或指定设备下的键位图标与可读标签信息。
@abstract
func get_action_glyph(
	action: StringName,
	device_type: int = -1,
	slot: int = Slot.PRIMARY
) -> InputGlyphInfo


## 获取指定动作在特定设备与槽位下的复合键副本。
@abstract
func get_action_chord(
	action: StringName,
	device_type: int,
	slot: int = Slot.PRIMARY
) -> InputChord


## 获取全部受管动作名称列表。
@abstract
func get_managed_actions(context_filter: int = -1) -> Array[StringName]


## 设置全局手柄摇杆死区。
@abstract
func set_joy_deadzone(deadzone: float) -> void


## 获取全局手柄摇杆死区。
@abstract
func get_joy_deadzone() -> float


## 手动切换或模拟当前输入设备与手柄品牌。
@abstract
func simulate_device(device_type: int, joy_brand: int = -1) -> void


## 导出与出厂基线不同的增量键位补丁字典。
@abstract
func export_bindings() -> Dictionary


## 从增量补丁字典恢复用户自定义键位映射。
@abstract
func import_bindings(payload: Dictionary) -> Result
#endregion
