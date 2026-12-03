class_name PatchPackEntry
extends RefCounted

## 单个分包在签名清单中的元数据契约。

#region Pack Entry Fields
## 分包全局唯一标识，例如 meta、framework、shared、mod_parkour。
var id: String = ""

## 内容寻址分包文件名，例如 mod_parkour_a1b2c3d4.spck。
var file: String = ""

## 分包完整字节流的 64 位小写十六进制 SHA-256 摘要。
var sha256: String = ""

## 分包完整字节长度，用于进度计算、空间预检与落盘校验。
var size: int = 0

## 该分包最近一次内容变更时的发版序列号。
var seq: int = 0

## 分包交付阶段标识，取值为 PatchManifest.STAGE_BOOT 或 PatchManifest.STAGE_ON_DEMAND。
var stage: String = PatchManifest.STAGE_BOOT

## 该分包变更后是否必须退出并重新进入游戏由冷启预挂载生效。
var restart_required: bool = false

## 该分包依赖的前置分包唯一标识列表，规划器将按拓扑顺序展开。
var deps: PackedStringArray = PackedStringArray()
#endregion


## 从 JSON 字典校验并构造单个分包元数据实例。
static func from_dict(data: Dictionary) -> Result:
	var entry: PatchPackEntry = PatchPackEntry.new()
	entry.id = str(data.get("id", "")).strip_edges()
	entry.file = str(data.get("file", "")).strip_edges()
	entry.sha256 = str(data.get("sha256", "")).strip_edges().to_lower()
	entry.size = int(data.get("size", 0))
	entry.seq = int(data.get("seq", 0))
	entry.stage = str(data.get("stage", PatchManifest.STAGE_BOOT)).strip_edges()
	entry.restart_required = bool(data.get("restart_required", false))

	if entry.id.is_empty() or entry.file.is_empty() or entry.sha256.is_empty():
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Pack entry missing id, file, or sha256.")
	if entry.size < 0 or entry.seq < 0:
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Pack entry size and seq must be non-negative.")
	if entry.stage != PatchManifest.STAGE_BOOT and entry.stage != PatchManifest.STAGE_ON_DEMAND:
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Invalid pack stage: %s" % entry.stage)

	var deps_val: Variant = data.get("deps", [])
	if deps_val is Array:
		for raw_dep: Variant in deps_val as Array:
			var dep_id: String = str(raw_dep).strip_edges()
			if not dep_id.is_empty():
				entry.deps.append(dep_id)

	return Result.ok(entry)


## 序列化为普通字典结构。
func to_dict() -> Dictionary:
	var dep_list: Array[String] = []
	for d: String in deps:
		dep_list.append(d)
	return {
		"id": id,
		"file": file,
		"sha256": sha256,
		"size": size,
		"seq": seq,
		"stage": stage,
		"restart_required": restart_required,
		"deps": dep_list,
	}
