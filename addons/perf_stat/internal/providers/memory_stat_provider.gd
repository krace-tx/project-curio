extends PerfStatProvider

## 引擎静态内存、活跃对象计数与游离孤儿节点泄漏监控提供器

const MIB: float = 1048576.0


func get_group_id() -> StringName:
	return &"memory"


func get_title() -> String:
	return "STAT MEMORY"


func get_short_label() -> String:
	return "Mem"


## 标题栏优先显示游离孤儿节点告警，其次显示静态堆单向爬升斜率
func get_card_badge(ctx: Dictionary) -> Dictionary:
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	if orphans > 0:
		return {
			"text": "LEAK %d" % orphans,
			"severity": Severity.CRIT,
		}
	var analyzer: RefCounted = ctx.get("analyzer", null) as RefCounted
	if analyzer != null:
		var trend: Dictionary = analyzer.get_memory_trend()
		if bool(trend.get("leaking", false)):
			return {
				"text": "+%.1f MiB/m" % float(trend.get("slope", 0.0)),
				"severity": Severity.WARN,
			}
	return {}


## 提取静态堆内存及对象实例计数，发现孤儿节点立即标红告警
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	# Performance.MEMORY_STATIC：引擎与脚本当前占用的静态堆内存 MiB
	var mem_cur: float = Performance.get_monitor(Performance.MEMORY_STATIC) / MIB
	# Performance.MEMORY_STATIC_MAX：本进程生命周期内静态堆内存到达的最高水位 MiB
	var mem_peak: float = Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / MIB
	# Performance.OBJECT_COUNT：当前内存中存活的 Object 实例总数
	var objs: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	# Performance.OBJECT_RESOURCE_COUNT：当前常驻内存的 Resource 资源实例数
	var resources: int = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	# Performance.OBJECT_NODE_COUNT：当前存在的 Node 节点实例总数
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	# Performance.OBJECT_ORPHAN_NODE_COUNT：已创建但未挂载到场景树且未释放的游离孤儿节点数
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	return [
		# Static：当前静态堆占用 MiB
		row("Static", "%.1f MiB" % mem_cur, Severity.OK),
		# Peak：运行期静态堆峰值水位 MiB
		row("Peak", "%.1f MiB" % mem_peak, Severity.OK),
		# Objects：存活 Object 对象总数
		row("Objects", str(objs), Severity.OK),
		# Resources：常驻 Resource 资源实例数
		row("Resources", str(resources), Severity.OK),
		# Nodes：存活 Node 节点总数
		row("Nodes", str(nodes), Severity.OK),
		# Orphans：游离未释放孤儿节点数，大于 0 即判定为 CRIT 泄漏告警
		row("Orphans", str(orphans), Severity.CRIT if orphans > 0 else Severity.OK),
	]
