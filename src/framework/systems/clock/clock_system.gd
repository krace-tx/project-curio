class_name ClockSystem
extends RefCounted

## 权威时钟与单调计时公开门面服务。
##
## 定位：归属 framework/systems/clock，严格区分单调计时、本地墙上时钟与服务端校准权威时间戳。
## 核心流程：未校时阶段回退系统墙钟 -> sync 记录服务端时间锚点与本地单调刻度 -> 基于单调增量抵御客户端改表。
## 依赖边界：仅依赖 Result 与引擎原生 Time 单例，游戏内模拟倍速与暂停由业务层独立管理。

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"clock"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Constants
## 每秒对应的毫秒换算常量。
const _MS_PER_SECOND: int = 1000
#endregion

#region State
## 是否已完成至少一次服务端权威时间同步。
var _synced: bool = false
## 最近一次同步时的服务端 Unix 毫秒基准。
var _sync_server_msec: int = 0
## 最近一次同步时的本地单调时钟毫秒锚点。
var _sync_tick_msec: int = 0
#endregion

#region Lifecycle
## 初始化时钟服务。
func initialize() -> Result:
	return Result.ok()
#endregion

#region Public API
## 返回当前权威 Unix 秒级时间戳，未校时前取自本地系统墙钟。
func now() -> int:
	@warning_ignore("integer_division")
	return now_msec() / _MS_PER_SECOND


## 返回当前权威 Unix 毫秒时间戳，校时后基于单调时钟推算。
func now_msec() -> int:
	if not _synced:
		return system_unix_msec()
	return _sync_server_msec + (Time.get_ticks_msec() - _sync_tick_msec)


## 返回自引擎启动起单调递增的毫秒刻度，用于超时与冷却计算。
func monotonic_msec() -> int:
	return Time.get_ticks_msec()


## 返回自引擎启动起单调递增的微秒刻度，用于高精度性能采样。
func monotonic_usec() -> int:
	return Time.get_ticks_usec()


## 返回本地操作系统墙上时钟 Unix 毫秒时间戳。
func system_unix_msec() -> int:
	return int(Time.get_unix_time_from_system() * _MS_PER_SECOND)


## 返回经服务端校准后的估算权威 Unix 毫秒时间戳。
func estimated_server_time_ms() -> int:
	return now_msec()


## 以服务端下发的 Unix 毫秒时间戳校准本地权威时钟，非法非正数返回错误。
func sync(server_unix_msec: int) -> Result:
	if server_unix_msec <= 0:
		return Result.err_code("Clock.InvalidServerTime", "Sync failed: server time is invalid.")
	_sync_server_msec = server_unix_msec
	_sync_tick_msec = Time.get_ticks_msec()
	_synced = true
	return Result.ok()


## 返回当前权威时间是否已完成服务端校准。
func is_trusted() -> bool:
	return _synced
#endregion
