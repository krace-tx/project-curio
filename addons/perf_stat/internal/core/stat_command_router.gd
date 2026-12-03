extends RefCounted

## 类 Unreal 控制台指令解析、别名映射与 Tab 自动补全路由器

const ALIASES: Dictionary = {
	&"bar": &"strip",
	&"compact": &"strip",
	&"mem": &"memory",
	&"phys": &"physics",
	&"graph": &"unitgraph",
	&"scope": &"scopes",
}

## 控制台 viewmode 指令到引擎 Viewport.DebugDraw 调试视图的数据语义映射
const VIEWMODES: Dictionary = {
	# 恢复正常完整光照、阴影与后处理渲染管线
	&"lit": Viewport.DEBUG_DRAW_DISABLED,
	# 仅绘制三角面网格线框，用于定位高面数模型与 LOD 切换距离
	&"wireframe": Viewport.DEBUG_DRAW_WIREFRAME,
	# 像素过度绘制热力叠加，亮度越高代表片元着色重复绘制倍数越高
	&"overdraw": Viewport.DEBUG_DRAW_OVERDRAW,
	# 剔除全部实时光照与阴影计算，单独测量漫反射贴图与几何体耗时
	&"unshaded": Viewport.DEBUG_DRAW_UNSHADED,
	# 剥离材质贴图仅保留光照亮度贡献，诊断多光源叠加与全局光照衰减
	&"lighting": Viewport.DEBUG_DRAW_LIGHTING,
	# 输出视口表面世界法线缓冲区色彩，核查法线贴图与模型平滑组朝向
	&"normal": Viewport.DEBUG_DRAW_NORMAL_BUFFER,
	# 可视化实时阴影贴图图集分配分布与分辨率利用率
	&"shadow": Viewport.DEBUG_DRAW_SHADOW_ATLAS,
	# 高亮展示场景中生效的 OccluderInstance3D 遮挡剔除几何体覆盖范围
	&"occluders": Viewport.DEBUG_DRAW_OCCLUDERS,
}

var _runtime: Node = null


func _init(p_runtime: Node) -> void:
	_runtime = p_runtime


## 解析并派发单条控制台调试指令，返回精简执行反馈
func execute(raw_command: String) -> String:
	var cleaned: String = raw_command.strip_edges()
	if cleaned.is_empty():
		return ""
	var parts: PackedStringArray = cleaned.split(" ", false)
	if parts.is_empty():
		return ""

	var verb: String = parts[0].to_lower()
	match verb:
		"stat":
			return _exec_stat(parts)
		"viewmode":
			return _exec_viewmode(parts)
		"perf.scale":
			return _exec_scale(parts)
		"perf.clear":
			_runtime.clear_screen()
			return "Cleared screen feed and scope timers"
		"help":
			var msg: String = "Commands: stat strip | fps | unit | unitgraph | rhi | pso | memory | physics | scopes | all | none, viewmode lit | wireframe | overdraw | unshaded | lighting | normal, perf.scale, perf.clear"
			_runtime.print_screen(msg, Color(0.55, 0.88, 1.0), 6.0, &"perf_help")
			return msg
	return "Unknown command: " + verb


## 根据当前输入前缀返回首个匹配的完整指令候选项
func complete(prefix: String) -> String:
	var trimmed: String = prefix.strip_edges().to_lower()
	var candidates: Array[String] = [
		"stat strip",
		"stat fps",
		"stat unit",
		"stat unitgraph",
		"stat rhi",
		"stat pso",
		"stat memory",
		"stat physics",
		"stat scopes",
		"stat all",
		"stat none",
		"viewmode lit",
		"viewmode wireframe",
		"viewmode overdraw",
		"viewmode unshaded",
		"viewmode lighting",
		"viewmode normal",
		"perf.scale 1.0",
		"perf.clear",
		"help",
	]
	if trimmed.is_empty():
		return candidates[0]
	for cand: String in candidates:
		if cand.begins_with(trimmed):
			return cand
	return prefix


## 将渲染视图指令名映射为引擎 Viewport.DebugDraw 枚举值，未命中返回 -1
func resolve_viewmode_enum(mode_name: StringName) -> int:
	var key: StringName = StringName(String(mode_name).strip_edges().to_lower())
	if VIEWMODES.has(key):
		return int(VIEWMODES[key])
	return -1


func _exec_stat(parts: PackedStringArray) -> String:
	if parts.size() < 2:
		return "Usage: stat strip | fps | unit | unitgraph | rhi | pso | memory | physics | scopes | all | none"

	var raw_arg: StringName = StringName(parts[1].to_lower())
	if raw_arg == &"none" or raw_arg == &"off":
		_runtime.set_all_groups(false)
		return "Disabled all stat groups"
	if raw_arg == &"all":
		_runtime.set_all_groups(true)
		return "Enabled all stat groups"

	var gid: StringName = ALIASES.get(raw_arg, raw_arg) as StringName
	if not _runtime.has_group(gid):
		return "Unknown stat group: " + String(raw_arg)

	if parts.size() >= 3:
		var flag_tok: String = parts[2].to_lower()
		if flag_tok == "on" or flag_tok == "1" or flag_tok == "true":
			_runtime.set_group(gid, true)
			return "Stat %s ON" % String(gid)
		if flag_tok == "off" or flag_tok == "0" or flag_tok == "false":
			_runtime.set_group(gid, false)
			return "Stat %s OFF" % String(gid)
		return "Invalid stat flag: " + flag_tok

	var now_on: bool = _runtime.toggle(gid)
	return "Stat %s %s" % [String(gid), "ON" if now_on else "OFF"]


func _exec_viewmode(parts: PackedStringArray) -> String:
	if parts.size() < 2:
		return "Usage: viewmode lit | wireframe | overdraw | unshaded | lighting | normal"
	var mode_key: StringName = StringName(parts[1].to_lower())
	if not _runtime.set_viewmode(mode_key):
		return "Unknown viewmode: " + String(mode_key)
	return "Viewmode set to " + String(mode_key)


func _exec_scale(parts: PackedStringArray) -> String:
	if parts.size() < 2:
		return "Usage: perf.scale 1.0"
	var val: float = clampf(float(parts[1]), 0.75, 2.0)
	_runtime.set_hud_scale(val)
	return "HUD scale %.2f" % val
