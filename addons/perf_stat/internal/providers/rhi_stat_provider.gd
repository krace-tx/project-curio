extends PerfStatProvider

## 渲染接口提交批次、图元数量与显存占用统计提供器

const MIB: float = 1048576.0


func get_group_id() -> StringName:
	return &"rhi"


func get_title() -> String:
	return "STAT RHI"


func get_short_label() -> String:
	return "RHI"


## 返回显存中贴图与缓冲区的构成占比分段条
func get_card_visual(_ctx: Dictionary) -> Dictionary:
	var vram: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / MIB
	var tex_mem: float = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / MIB
	var buf_mem: float = Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / MIB
	return {
		"kind": "ratio_bar",
		"total": vram,
		"segments": [
			{"label": "Tex", "val": tex_mem, "color": Color(0.32, 0.76, 0.98)},
			{"label": "Buf", "val": buf_mem, "color": Color(0.98, 0.78, 0.28)},
		],
	}


## 提取当前帧 DrawCall、图元规模及纹理缓冲显存开销
func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	# 当帧提交至图形后端的 Draw Call 总批次数，阈值 800/2000
	var draws: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	# 当帧送入光栅化的图元与三角面总数，阈值 500000/1500000
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	# 当帧经过视锥剔除后进入渲染流程的可见实例总数
	var objs: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	# 图形驱动与引擎当前实际占用的总显存 MiB
	var vram: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / MIB
	# 当前显存中各类贴图纹理资源占用 MiB
	var tex_mem: float = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / MIB
	# 当前显存中顶点、索引与常量缓冲区占用 MiB
	var buf_mem: float = Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / MIB

	return [
		# Draw Calls：总绘制调用批次数，进度条满格基准 2000
		row("Draw Calls", str(draws), budget_severity(float(draws), 800.0, 2000.0), float(draws) / 2000.0),
		# Primitives：总光栅化图元三角面数，自动缩写为 K 或 M，进度条基准 1500000
		row("Primitives", _format_compact(prims), budget_severity(float(prims), 500000.0, 1500000.0), float(prims) / 1500000.0),
		# Objects：当帧可见渲染实例对象总数
		row("Objects", str(objs), Severity.OK),
		# VRAM：总显存占用 MiB
		row("VRAM", "%.1f MiB" % vram, Severity.OK),
		# Textures：显存纹理资源占用 MiB
		row("Textures", "%.1f MiB" % tex_mem, Severity.OK),
		# Buffers：显存几何与缓冲占用 MiB
		row("Buffers", "%.1f MiB" % buf_mem, Severity.OK),
	]


func _format_compact(count: int) -> String:
	if count >= 1000000:
		return "%.2f M" % (float(count) / 1000000.0)
	if count >= 1000:
		return "%.1f K" % (float(count) / 1000.0)
	return str(count)
