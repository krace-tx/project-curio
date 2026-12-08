class_name FocusPausePolicy
extends RefCounted

## 窗口失焦与系统挂起三级裁决契约。[br]
##
## [b]定位：[/b]提供框架级失焦暂停策略枚举及无副作用纯函数裁决规则。[br]
## [b]优先级：[/b]操作系统级强制挂起 > 当前玩法状态机系统策略 > 玩家本地设置偏好。[br]
## [b]依赖边界：[/b]仅依赖 Godot 内置基类，供框架核心与上层业务共享。

#region Policy Enum
## 桌面窗口失焦时的系统级暂停权限策略枚举。[br]
## - [code]ALLOW_USER_CONTROL[/code]：由玩家本地偏好开关决定失焦是否暂停逻辑。[br]
## - [code]FORCE_PAUSE[/code]：窗口失焦时强制冻结游戏逻辑树与音频播放。[br]
## - [code]FORCE_KEEP_RUNNING[/code]：窗口失焦时保持逻辑运行，仅允许后台静音与降帧。
enum Mode {
	## 允许由玩家设备本地偏好开关决定失焦是否暂停游戏逻辑
	ALLOW_USER_CONTROL = 0,
	## 系统强制在窗口失焦时同步冻结游戏逻辑树与音频播放
	FORCE_PAUSE = 1,
	## 系统强制在窗口失焦时保持游戏逻辑运行，仅放行玩家后台静音与降帧
	FORCE_KEEP_RUNNING = 2,
}
#endregion


#region Pure Arbitration Rules
## 按三级优先级裁决当前是否应冻结游戏逻辑树与场景运行态。[br]
## [param os_suspended] 是否收到移动端或主机系统的强制挂起通知。[br]
## [param window_focused] 当前窗口是否持有操作系统前台焦点。[br]
## [param policy_mode] 当前生效的系统级玩法策略模式。[br]
## [param user_pause_on_focus_out] 玩家本地配置的失焦自动暂停开关。[br]
## @return 返回 [code]true[/code] 表示应暂停游戏逻辑。
static func resolve_logic_pause(
	os_suspended: bool,
	window_focused: bool,
	policy_mode: Mode,
	user_pause_on_focus_out: bool
) -> bool:
	if os_suspended:
		return true
	if window_focused:
		return false
	match policy_mode:
		Mode.FORCE_PAUSE:
			return true
		Mode.FORCE_KEEP_RUNNING:
			return false
		_:
			return user_pause_on_focus_out


## 按三级优先级裁决当前是否应系统级强制冻结音频流时钟。[br]
## 仅操作系统挂起或系统强制暂停模式会冻结音频流；其余后台场景由混音器静音独立控制。[br]
## [param os_suspended] 是否处于操作系统级强制挂起状态。[br]
## [param window_focused] 当前窗口是否持有前台焦点。[br]
## [param policy_mode] 当前生效的系统级玩法策略模式。[br]
## @return 返回 [code]true[/code] 表示应冻结音频流与音频补间。
static func resolve_audio_freeze(
	os_suspended: bool,
	window_focused: bool,
	policy_mode: Mode
) -> bool:
	if os_suspended:
		return true
	if window_focused:
		return false
	return policy_mode == Mode.FORCE_PAUSE


## 将策略枚举值转换为用于日志与诊断快照的可读名称。
static func mode_to_name(mode: Mode) -> String:
	match mode:
		Mode.FORCE_PAUSE:
			return "FORCE_PAUSE"
		Mode.FORCE_KEEP_RUNNING:
			return "FORCE_KEEP_RUNNING"
		_:
			return "ALLOW_USER_CONTROL"
#endregion
