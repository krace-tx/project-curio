class_name PatchManifest
extends RefCounted

## 远端与本地签名清单的数据契约模型。[br]
##
## [b]核心职责：[/b][br]
## 1. 承载版本序列号、最低强更构建指纹、CDN 镜像表与有序分包元数据条目；[br]
## 2. 提供纯只读分包索引查询与序列化还原能力，不持有网络或磁盘副作用。

#region Stage Constants
## 启动阶段必须检查并完成更新的分包阶段标识。
const STAGE_BOOT: String = "boot"

## 进入玩法前再按需拉取并热挂载的分包阶段标识。
const STAGE_ON_DEMAND: String = "on_demand"
#endregion


#region Manifest Fields
## 清单协议结构版本号，用于向后兼容演进。
var schema_version: int = 1

## 本清单绑定的客户端引擎与密钥构建指纹标识。
var build_id: String = ""

## 本清单对应的目标运行平台标识，例如 windows、macos、android、ios。
var platform: String = ""

## 全局单调递增发版序列号，用于整批防回滚与黑名单熔断判定。
var release_seq: int = 0

## 允许热更新的最低客户端构建指纹；与当前 build_id 不一致时触发整包强更。
var min_force_update_build: String = ""

## 本次发包可用的 CDN 镜像基础地址列表，按序故障切换。
var cdn_mirrors: PackedStringArray = PackedStringArray()

## 清单声明的全部有序分包元数据条目列表。
var packs: Array[PatchPackEntry] = []

## 原始未重序列化的清单 UTF-8 字节流，用于精确签名核验与原样落盘。
var raw_bytes: PackedByteArray = PackedByteArray()

## 与 raw_bytes 配套的离线 Ed25519 原始签名字节流。
var signature_bytes: PackedByteArray = PackedByteArray()

var _pack_index: Dictionary = {}
#endregion


## 从原始清单字节流与可选签名字节流解析并构建强类型清单实例。
static func from_bytes(json_bytes: PackedByteArray, sig_bytes: PackedByteArray = PackedByteArray()) -> Result:
	if json_bytes.is_empty():
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest payload is empty.")
	var text: String = json_bytes.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest JSON root must be a Dictionary.")
	var res: Result = from_dict(parsed as Dictionary)
	if res.is_err():
		return res
	var manifest: PatchManifest = res.value as PatchManifest
	manifest.raw_bytes = json_bytes.duplicate()
	manifest.signature_bytes = sig_bytes.duplicate()
	return Result.ok(manifest)


## 从已解析 JSON 字典校验并构建强类型清单实例。
static func from_dict(data: Dictionary) -> Result:
	var manifest: PatchManifest = PatchManifest.new()
	manifest.schema_version = int(data.get("schema_version", 1))
	manifest.build_id = str(data.get("build_id", "")).strip_edges()
	manifest.platform = str(data.get("platform", "")).strip_edges()
	manifest.release_seq = int(data.get("release_seq", 0))
	manifest.min_force_update_build = str(data.get("min_force_update_build", "")).strip_edges()

	if manifest.build_id.is_empty():
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest missing required build_id.")
	if manifest.release_seq < 0:
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest release_seq must be non-negative.")

	var mirrors_val: Variant = data.get("cdn_mirrors", [])
	if mirrors_val is Array:
		for item: Variant in mirrors_val as Array:
			var url: String = str(item).strip_edges()
			if not url.is_empty():
				manifest.cdn_mirrors.append(url)

	var packs_val: Variant = data.get("packs", [])
	if not (packs_val is Array):
		return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest packs must be an Array.")

	for raw_pack: Variant in packs_val as Array:
		if not (raw_pack is Dictionary):
			return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Manifest pack item must be a Dictionary.")
		var entry_res: Result = PatchPackEntry.from_dict(raw_pack as Dictionary)
		if entry_res.is_err():
			return entry_res
		var entry: PatchPackEntry = entry_res.value as PatchPackEntry
		if manifest._pack_index.has(entry.id):
			return Result.err_code(PatchState.ERR_MANIFEST_SCHEMA, "Duplicate pack id in manifest: %s" % entry.id)
		manifest.packs.append(entry)
		manifest._pack_index[entry.id] = entry

	return Result.ok(manifest)


## 按分包唯一标识查询对应分包条目，未命中时返回空。
func get_pack(pack_id: String) -> PatchPackEntry:
	var found: Variant = _pack_index.get(pack_id, null)
	return found as PatchPackEntry if found is PatchPackEntry else null


## 检查清单是否包含指定分包唯一标识。
func has_pack(pack_id: String) -> bool:
	return _pack_index.has(pack_id)


## 收集清单中所有分包引用的内容寻址文件名数组，供垃圾回收保留集合使用。
func get_all_files() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for entry: PatchPackEntry in packs:
		if not entry.file.is_empty():
			result.append(entry.file)
	return result


## 序列化为普通字典结构，供日志诊断与测试构造使用。
func to_dict() -> Dictionary:
	var pack_dicts: Array[Dictionary] = []
	for entry: PatchPackEntry in packs:
		pack_dicts.append(entry.to_dict())
	var mirror_list: Array[String] = []
	for m: String in cdn_mirrors:
		mirror_list.append(m)
	return {
		"schema_version": schema_version,
		"build_id": build_id,
		"platform": platform,
		"release_seq": release_seq,
		"min_force_update_build": min_force_update_build,
		"cdn_mirrors": mirror_list,
		"packs": pack_dicts,
	}
