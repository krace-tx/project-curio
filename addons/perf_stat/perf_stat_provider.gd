class_name PerfStatProvider
extends RefCounted

## 模块化运行时性能指标提供器公共基类

## 指标预算严重程度分级枚举
enum Severity {
	OK = 0,
	WARN = 1,
	CRIT = 2,
}


## 构造单列指标卡片显示行数据
static func row(
	label: String,
	value: String,
	severity: int = Severity.OK,
	ratio: float = -1.0,
	bar_color: Color = Color(0.0, 0.0, 0.0, 0.0)
) -> Dictionary:
	return row_pair(label, value, "", severity, ratio, bar_color)


## 构造带独立主副列与行内进度条的指标卡片行数据
static func row_pair(
	label: String,
	col_a: String,
	col_b: String,
	severity: int = Severity.OK,
	ratio: float = -1.0,
	bar_color: Color = Color(0.0, 0.0, 0.0, 0.0)
) -> Dictionary:
	return {
		"label": label,
		"value": col_a,
		"sub_value": col_b,
		"severity": severity,
		"ratio": ratio,
		"bar_color": bar_color,
	}


## 按正向耗时或数量阈值判定指标严重程度
static func budget_severity(val: float, warn_at: float, crit_at: float) -> int:
	if val >= crit_at:
		return Severity.CRIT
	if val >= warn_at:
		return Severity.WARN
	return Severity.OK


## 按逆向帧率阈值判定指标严重程度
static func inverse_budget_severity(val: float, warn_below: float, crit_below: float) -> int:
	if val <= crit_below:
		return Severity.CRIT
	if val <= warn_below:
		return Severity.WARN
	return Severity.OK


## 返回唯一指标组标识，同时用于指令路由与快捷按钮匹配
func get_group_id() -> StringName:
	return &""


## 返回显示在右侧统计卡片顶部的高亮标题
func get_title() -> String:
	return ""


## 返回显示在底部快捷切换栏的紧凑短标签
func get_short_label() -> String:
	return String(get_group_id()).to_upper()


## 返回双列数值区表头标签，空数组表示单列数值布局
func get_column_headers() -> PackedStringArray:
	return PackedStringArray()


## 返回卡片标题栏右侧附加诊断状态徽标，空字典表示不显示
func get_card_badge(_ctx: Dictionary) -> Dictionary:
	return {}


## 返回声明式微图表描述字典，空字典表示不绘制嵌入式图表
func get_card_visual(_ctx: Dictionary) -> Dictionary:
	return {}


## 声明当前指标组是否依赖引擎底层 RenderingServer GPU 时间戳采集
func requires_gpu_timing() -> bool:
	return false


## 激活期间每帧调用以向环形缓冲区写入原始遥测样本
func sample(_ctx: Dictionary) -> void:
	pass


## 按显示节流频率生成卡片正文行，返回空数组时跳过文本卡片绘制
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	return []


## 指标组关闭时重置内部滑动窗口与累计状态
func reset() -> void:
	pass
