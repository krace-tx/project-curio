extends Node

## 零泄漏运行时性能统计与屏幕调试打印公共门面

const _RUNTIME_PATH: String = "res://addons/perf_stat/internal/perf_stat_runtime.gd"

var _runtime: Node = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_ensure_runtime_loaded()


## 查询当前运行环境是否成功挂载内部监控核
func is_available() -> bool:
	_ensure_runtime_loaded()
	return _runtime != null


func _ensure_runtime_loaded() -> void:
	if _runtime != null:
		return
	# 采用字符串路径动态加载，确保未启用 perf_overlay 的正式发布包彻底剥离 internal 目录且零依赖泄漏
	if (OS.is_debug_build() or OS.has_feature("perf_overlay")) and ResourceLoader.exists(_RUNTIME_PATH):
		var runtime_script: Script = ResourceLoader.load(_RUNTIME_PATH, "Script") as Script
		if runtime_script != null:
			_runtime = runtime_script.new() as Node
			if _runtime != null:
				add_child(_runtime)


## 解析并执行类 Unreal 调试指令并返回简明结果文本
func exec(command: String) -> String:
	if _runtime == null:
		return ""
	return str(_runtime.call("exec", command))


## 反转指定指标组的激活状态并返回切换后结果
func toggle(group_id: StringName) -> bool:
	if _runtime == null:
		return false
	return bool(_runtime.call("toggle", group_id))


## 显式启用或关闭指定性能指标组
func set_group(group_id: StringName, enabled: bool) -> void:
	if _runtime != null:
		_runtime.call("set_group", group_id, enabled)


## 查询指定指标组当前是否处于采样绘制状态
func is_group_active(group_id: StringName) -> bool:
	if _runtime == null:
		return false
	return bool(_runtime.call("is_group_active", group_id))


## 运行时切换当前视口渲染调试视图模式
func set_viewmode(mode_name: StringName) -> bool:
	if _runtime == null:
		return false
	return bool(_runtime.call("set_viewmode", mode_name))


## 动态调整叠加 HUD 的整体缩放倍率
func set_hud_scale(scale: float) -> void:
	if _runtime != null:
		_runtime.call("set_hud_scale", scale)


## 向屏幕左上角输出调试文本，传入非空 slot_key 时支持同槽位原地覆写防刷屏
func print_screen(
	text: String,
	color: Color = Color(0.92, 0.96, 1.0),
	ttl: float = 3.0,
	slot_key: StringName = &""
) -> void:
	if _runtime != null:
		_runtime.call("print_screen", text, color, ttl, slot_key)


## 立即清空全部屏幕打印消息与自定义作用域统计
func clear_screen() -> void:
	if _runtime != null:
		_runtime.call("clear_screen")


## 标记自定义 CPU 性能统计作用域起点
func begin_scope(scope_id: StringName) -> void:
	if _runtime != null:
		_runtime.call("begin_scope", scope_id)


## 结束指定 CPU 性能统计作用域并返回本次耗时毫秒数
func end_scope(scope_id: StringName) -> float:
	if _runtime == null:
		return 0.0
	return float(_runtime.call("end_scope", scope_id))


## 向运行时注册表动态挂载自定义指标提供器
func register_provider(provider: PerfStatProvider) -> void:
	if _runtime != null:
		_runtime.call("register_provider", provider)


## 呼出或收起底部交互式控制台命令行
func toggle_console() -> void:
	if _runtime != null:
		_runtime.call("toggle_console")


## 呼出或收起顶部紧凑快捷指标切换条
func toggle_quick_bar() -> void:
	if _runtime != null:
		_runtime.call("toggle_quick_bar")
