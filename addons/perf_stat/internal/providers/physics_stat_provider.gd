extends PerfStatProvider

## 物理刚体、碰撞对、休眠岛与音频输出延迟监控提供器


func get_group_id() -> StringName:
	return &"physics"


func get_title() -> String:
	return "STAT PHYSICS"


func get_short_label() -> String:
	return "Phys"


## 采集 3D 与 2D 物理模拟负载规模及音频流输出延迟
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	# Performance.PHYSICS_3D_ACTIVE_OBJECTS：3D 物理世界中激活非休眠刚体与碰撞体数量，阈值 250/800
	var bodies_3d: int = int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	# Performance.PHYSICS_3D_COLLISION_PAIRS：3D 广义碰撞阶段生成的候选碰撞接触对总数
	var pairs_3d: int = int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS))
	# Performance.PHYSICS_3D_ISLAND_COUNT：3D 约束求解划分的独立连通岛个数
	var islands_3d: int = int(Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT))
	# Performance.PHYSICS_2D_ACTIVE_OBJECTS：2D 物理世界中激活非休眠刚体与碰撞体数量，阈值 250/800
	var bodies_2d: int = int(Performance.get_monitor(Performance.PHYSICS_2D_ACTIVE_OBJECTS))
	# Performance.PHYSICS_2D_COLLISION_PAIRS：2D 广义碰撞阶段生成的候选碰撞接触对总数
	var pairs_2d: int = int(Performance.get_monitor(Performance.PHYSICS_2D_COLLISION_PAIRS))
	# Performance.AUDIO_OUTPUT_LATENCY：音频服务器混音输出缓冲延迟折算毫秒，阈值 40/80 ms
	var audio_ms: float = Performance.get_monitor(Performance.AUDIO_OUTPUT_LATENCY) * 1000.0

	return [
		# 3D Bodies：激活 3D 物理对象数，进度条基准 800
		row("3D Bodies", str(bodies_3d), budget_severity(float(bodies_3d), 250.0, 800.0), float(bodies_3d) / 800.0),
		# 3D Pairs：3D 候选碰撞接触对数量
		row("3D Pairs", str(pairs_3d), Severity.OK),
		# 3D Islands：3D 独立物理求解岛数量
		row("3D Islands", str(islands_3d), Severity.OK),
		# 2D Bodies：激活 2D 物理对象数，进度条基准 800
		row("2D Bodies", str(bodies_2d), budget_severity(float(bodies_2d), 250.0, 800.0), float(bodies_2d) / 800.0),
		# 2D Pairs：2D 候选碰撞接触对数量
		row("2D Pairs", str(pairs_2d), Severity.OK),
		# Audio Lat：音频混音输出缓冲延迟 ms，进度条基准 80 ms
		row("Audio Lat", "%.1f ms" % audio_ms, budget_severity(audio_ms, 40.0, 80.0), audio_ms / 80.0),
	]
