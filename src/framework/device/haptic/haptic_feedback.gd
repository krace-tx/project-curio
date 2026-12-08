class_name HapticFeedback
extends RefCounted

## 跨平台触觉反馈与双马达震动调度公开门面服务。
##
## 定位：归属 framework/device/haptic，统一语义强度输入并差异化适配手柄高低频双马达、移动手持震动与桌面视觉震屏信号。
## 核心流程：light/medium/heavy 经高优防打断与 25ms 节流窗裁决 -> 按当前活跃输入设备驱动物理马达并发射 haptic_pulsed -> 失焦或暂停立即急停。
## 依赖边界：仅依赖 BaseInputSystem、InputDeviceType 与 Result。

## 有效触觉脉冲触发时广播，供相机或界面组件桥接视觉微震冲量。
@warning_ignore("unused_signal")
signal haptic_pulsed(intensity: int, amplitude: float, duration_ms: int)

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"haptic"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"input"]
#endregion

#region Intensity & Preset Constants
## 触觉强度与抢占优先级枚举，数值越大抢占优先级越高。
enum Intensity {
	LIGHT = 1,
	MEDIUM = 2,
	HEAVY = 3,
	CUSTOM = 2,
}

## 预设轻触步长序列。
const LIGHT: Array[int] = [12]
## 预设中击步长序列。
const MEDIUM: Array[int] = [28]
## 预设重击步长序列。
const HEAVY: Array[int] = [40, 35, 60]

const _MIN_THROTTLE_MS: int = 25
const _JOY_MIN_SPINUP_MS: int = 35

const _MOBILE_LIGHT_STEPS: Array[int] = [12]
const _MOBILE_LIGHT_AMP: float = 0.35
const _MOBILE_MEDIUM_STEPS: Array[int] = [28]
const _MOBILE_MEDIUM_AMP: float = 0.70
const _MOBILE_HEAVY_STEPS: Array[int] = [40, 35, 60]
const _MOBILE_HEAVY_AMPS: Array[float] = [1.0, 0.85]

const _JOY_LIGHT_STEPS: Array[int] = [40]
const _JOY_LIGHT_WEAK: float = 0.35
const _JOY_LIGHT_STRONG: float = 0.0
const _JOY_MEDIUM_STEPS: Array[int] = [75]
const _JOY_MEDIUM_WEAK: float = 0.70
const _JOY_MEDIUM_STRONG: float = 0.45
const _JOY_HEAVY_STEPS: Array[int] = [110, 40, 130]
const _JOY_HEAVY_WEAK_1: float = 0.85
const _JOY_HEAVY_STRONG_1: float = 1.00
const _JOY_HEAVY_WEAK_2: float = 0.50
const _JOY_HEAVY_STRONG_2: float = 0.80
#endregion

#region Public & Private State
## 玩家全局震动总开关。
var enabled: bool = true

var _input_system: BaseInputSystem = null
var _token: int = 0
var _active_priority: int = 0
var _active_end_tick_ms: int = 0
var _last_trigger_tick_ms: int = -1000
#endregion


#region Lifecycle
func _init(input_system: BaseInputSystem = null) -> void:
	_input_system = input_system


## 注入输入系统依赖。
func set_input_system(input_system: BaseInputSystem) -> void:
	_input_system = input_system


## 绑定全局暂停与焦点信号并初始化触觉服务。
func initialize() -> Result:
	if EventBus != null:
		if not EventBus.app_paused.is_connected(_on_app_paused):
			EventBus.app_paused.connect(_on_app_paused)
		if not EventBus.window_focus_changed.is_connected(_on_window_focus_changed):
			EventBus.window_focus_changed.connect(_on_window_focus_changed)
	return Result.ok()


## 解绑全局信号并急停所有连接手柄马达。
func dispose() -> void:
	if EventBus != null:
		if EventBus.app_paused.is_connected(_on_app_paused):
			EventBus.app_paused.disconnect(_on_app_paused)
		if EventBus.window_focus_changed.is_connected(_on_window_focus_changed):
			EventBus.window_focus_changed.disconnect(_on_window_focus_changed)
	stop()
	_input_system = null
#endregion


#region Switch & Semantic Tier APIs
## 更新震动总开关，关闭时立即急停全部正在运行的马达。
func set_enabled(value: bool) -> void:
	enabled = value
	if not enabled:
		stop()


## 立即终止正在执行的震动序列与所有已连接手柄的物理马达。
func stop() -> void:
	_token += 1
	_active_priority = 0
	_active_end_tick_ms = 0
	for joy_id in Input.get_connected_joypads():
		Input.stop_joy_vibration(joy_id)


## 触发轻触级反馈。
func light() -> void:
	if not _try_acquire_slot(Intensity.LIGHT, _estimate_tier_duration(Intensity.LIGHT)):
		return
	if _is_joypad_active():
		_start_sequence(_JOY_LIGHT_STEPS, [_JOY_LIGHT_WEAK], [_JOY_LIGHT_STRONG], Intensity.LIGHT)
	else:
		_start_sequence(_MOBILE_LIGHT_STEPS, [_MOBILE_LIGHT_AMP], [0.0], Intensity.LIGHT)


## 触发中击级反馈。
func medium() -> void:
	if not _try_acquire_slot(Intensity.MEDIUM, _estimate_tier_duration(Intensity.MEDIUM)):
		return
	if _is_joypad_active():
		_start_sequence(_JOY_MEDIUM_STEPS, [_JOY_MEDIUM_WEAK], [_JOY_MEDIUM_STRONG], Intensity.MEDIUM)
	else:
		_start_sequence(_MOBILE_MEDIUM_STEPS, [_MOBILE_MEDIUM_AMP], [0.45], Intensity.MEDIUM)


## 触发重击级反馈，执行期间不被低优反馈打断。
func heavy() -> void:
	if not _try_acquire_slot(Intensity.HEAVY, _estimate_tier_duration(Intensity.HEAVY)):
		return
	if _is_joypad_active():
		_start_sequence(
			_JOY_HEAVY_STEPS,
			[_JOY_HEAVY_WEAK_1, _JOY_HEAVY_WEAK_2],
			[_JOY_HEAVY_STRONG_1, _JOY_HEAVY_STRONG_2],
			Intensity.HEAVY
		)
	else:
		_start_sequence(_MOBILE_HEAVY_STEPS, _MOBILE_HEAVY_AMPS, [1.0, 0.80], Intensity.HEAVY)


## 触发单次自定义时长与振幅的触觉震动。
func vibrate(
	duration_ms: int = 15,
	amplitude: float = -1.0,
	priority: int = Intensity.LIGHT
) -> void:
	if duration_ms <= 0:
		return
	if duration_ms == 15 and amplitude < 0.0 and priority == Intensity.LIGHT:
		light()
		return
	pattern([duration_ms], amplitude, priority)


## 按自定义步长与停顿序列执行节奏型震动。
func pattern(
	steps: Array[int],
	amplitude: float = -1.0,
	priority: int = Intensity.MEDIUM
) -> void:
	if steps.is_empty():
		return
	var resolved_priority := priority
	if steps == HEAVY and priority == Intensity.MEDIUM:
		resolved_priority = Intensity.HEAVY
	elif steps == LIGHT and priority == Intensity.MEDIUM:
		resolved_priority = Intensity.LIGHT

	var total_ms := _sum_steps_duration(steps)
	if total_ms <= 0 or not _try_acquire_slot(resolved_priority, total_ms):
		return

	var resolved_amp := clampf(amplitude, 0.0, 1.0) if amplitude >= 0.0 else _default_amp_for_priority(resolved_priority)
	var strong_amp := _default_strong_for_priority(resolved_priority, resolved_amp)
	_start_sequence(steps, [resolved_amp], [strong_amp], resolved_priority)


## 直接驱动手柄高低频双马达。
func rumble_joypad(
	weak_magnitude: float,
	strong_magnitude: float,
	duration_ms: int,
	priority: int = Intensity.CUSTOM
) -> void:
	if duration_ms <= 0:
		return
	var effective_ms := maxi(duration_ms, _JOY_MIN_SPINUP_MS) if _is_joypad_active() else duration_ms
	if not _try_acquire_slot(priority, effective_ms):
		return
	var weak := clampf(weak_magnitude, 0.0, 1.0)
	var strong := clampf(strong_magnitude, 0.0, 1.0)
	if weak <= 0.0 and strong <= 0.0:
		return
	_start_sequence([effective_ms], [weak], [strong], priority)
#endregion


#region Internal Arbitration & Execution
func _on_app_paused() -> void:
	stop()


func _on_window_focus_changed(focused: bool) -> void:
	if not focused:
		stop()


func _try_acquire_slot(priority: int, duration_ms: int) -> bool:
	if not enabled or duration_ms <= 0:
		return false
	var now_tick := Time.get_ticks_msec()
	if now_tick < _active_end_tick_ms:
		if priority < _active_priority:
			return false
		if priority == _active_priority and (now_tick - _last_trigger_tick_ms) < _MIN_THROTTLE_MS:
			return false
	elif priority <= _active_priority and (now_tick - _last_trigger_tick_ms) < _MIN_THROTTLE_MS:
		return false

	_token += 1
	_active_priority = priority
	_last_trigger_tick_ms = now_tick
	_active_end_tick_ms = now_tick + duration_ms
	return true


func _start_sequence(
	steps: Array[int],
	weak_or_mobile_amps: Array[float],
	strong_amps: Array[float],
	priority: int
) -> void:
	_play_step(steps, weak_or_mobile_amps, strong_amps, 0, priority, _token)


func _play_step(
	steps: Array[int],
	weak_or_mobile_amps: Array[float],
	strong_amps: Array[float],
	index: int,
	priority: int,
	token: int
) -> void:
	if token != _token or not enabled or index >= steps.size():
		return

	var duration_ms: int = steps[index]
	if duration_ms > 0:
		@warning_ignore("integer_division")
		var pulse_idx: int = index / 2
		var weak_amp: float = _pick_amp(weak_or_mobile_amps, pulse_idx, 0.5)
		var strong_amp: float = _pick_amp(strong_amps, pulse_idx, 0.0)
		var combined_amp: float = maxf(weak_amp, strong_amp)

		if _is_mobile_runtime():
			Input.vibrate_handheld(duration_ms, combined_amp)
		if _is_joypad_active():
			var joy_id := _input_system.active_joy_id
			var joy_ms := maxi(duration_ms, _JOY_MIN_SPINUP_MS)
			Input.start_joy_vibration(joy_id, weak_amp, strong_amp, float(joy_ms) / 1000.0)
		haptic_pulsed.emit(priority, combined_amp, duration_ms)

	if index + 1 >= steps.size():
		return

	var wait_ms: int = maxi(0, duration_ms) + maxi(0, steps[index + 1])
	if wait_ms <= 0:
		_play_step(steps, weak_or_mobile_amps, strong_amps, index + 2, priority, token)
		return

	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.create_timer(float(wait_ms) / 1000.0).timeout.connect(
			_play_step.bind(steps, weak_or_mobile_amps, strong_amps, index + 2, priority, token),
			CONNECT_ONE_SHOT
		)


func _is_joypad_active() -> bool:
	return (
		_input_system != null
		and is_instance_valid(_input_system)
		and _input_system.current_device == InputDeviceType.Type.JOYPAD
	)


static func _is_mobile_runtime() -> bool:
	if OS.has_feature("editor"):
		return false
	var os_name := OS.get_name()
	return os_name == "Android" or os_name == "iOS" or OS.has_feature("mobile")


func _estimate_tier_duration(tier: int) -> int:
	var use_joy := _is_joypad_active()
	match tier:
		Intensity.LIGHT:
			return _sum_steps_duration(_JOY_LIGHT_STEPS if use_joy else _MOBILE_LIGHT_STEPS)
		Intensity.MEDIUM:
			return _sum_steps_duration(_JOY_MEDIUM_STEPS if use_joy else _MOBILE_MEDIUM_STEPS)
		Intensity.HEAVY:
			return _sum_steps_duration(_JOY_HEAVY_STEPS if use_joy else _MOBILE_HEAVY_STEPS)
		_:
			return 30


static func _sum_steps_duration(steps: Array[int]) -> int:
	var total: int = 0
	for s: int in steps:
		if s > 0:
			total += s
	return total


static func _pick_amp(amps: Array[float], pulse_idx: int, fallback: float) -> float:
	if amps.is_empty():
		return fallback
	return clampf(amps[mini(pulse_idx, amps.size() - 1)], 0.0, 1.0)


static func _default_amp_for_priority(priority: int) -> float:
	match priority:
		Intensity.LIGHT:
			return _MOBILE_LIGHT_AMP
		Intensity.HEAVY:
			return 1.0
		_:
			return _MOBILE_MEDIUM_AMP


static func _default_strong_for_priority(priority: int, weak_amp: float) -> float:
	match priority:
		Intensity.LIGHT:
			return 0.0
		Intensity.HEAVY:
			return 1.0
		_:
			return clampf(weak_amp * 0.65, 0.0, 1.0)
#endregion
