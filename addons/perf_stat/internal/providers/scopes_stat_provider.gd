extends PerfStatProvider

## 自定义 CPU 作用域计时榜单提供器，按平滑毫秒耗时降序展示热点函数

const MAX_DISPLAY_SCOPES: int = 8
const BAR_COLOR: Color = Color(0.38, 0.86, 0.66)


func get_group_id() -> StringName:
	return &"scopes"


func get_title() -> String:
	return "STAT SCOPES"


func get_short_label() -> String:
	return "Scopes"


func get_column_headers() -> PackedStringArray:
	return PackedStringArray(["AVG", "PEAK"])


## 提取微秒剖析器前 N 项热点作用域双列均值与峰值及单帧调用次数
## 行数据含义：行标签 <scope_id> x<calls> 表示作用域名称与当帧调用次数，AVG 为 EMA 耗时 ms，PEAK 为最近 60 帧最大耗时 ms，同步向 Godot Profiler 注册 PerfStat/<scope_id> 曲线
func build_rows(ctx: Dictionary) -> Array[Dictionary]:
	var profiler: RefCounted = ctx.get("scope_profiler", null) as RefCounted
	if profiler == null:
		return []
	var snap: Array[Dictionary] = profiler.get_snapshot()
	if snap.is_empty():
		return [row("Active", "None", Severity.OK)]

	var rows: Array[Dictionary] = []
	var limit: int = mini(MAX_DISPLAY_SCOPES, snap.size())
	for i: int in range(limit):
		var item: Dictionary = snap[i]
		# 作用域单帧总耗时的 120 次样本 EMA 平滑毫秒数，阈值 2.0/8.0 ms
		var avg_ms: float = float(item["ema_ms"])
		# 该作用域最近 60 次统计窗口内的单帧最大耗时 ms
		var peak_ms: float = float(item["peak_ms"])
		# 当帧内 PerfStat.begin_scope 到 end_scope 累计命中次数
		var calls: int = int(item["calls"])
		rows.append(row_pair(
			"%s x%d" % [String(item["id"]), calls],
			"%.2f" % avg_ms,
			"%.2f" % peak_ms,
			budget_severity(avg_ms, 2.0, 8.0),
			avg_ms / 16.67,
			BAR_COLOR
		))
	return rows
