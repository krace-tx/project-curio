@tool
class_name AddressablePckBackend
extends RefCounted

## 原生 Godot PCK 分包导出后端，支持脱离加密套件在任意开源项目中独立打包分包与清单。
##
## 定位：读取 slice_plan.json 与 runtime_catalog.json，利用引擎原生 PCKPacker 写出标准 .pck 分包与 manifest.json。
## 核心流程：审计门禁前检 -> 收编各组文件及 .import 导入产物 -> PCKPacker 封包 -> 计算 SHA-256 写出清单。
## 依赖边界：归属 addons/addressables/builder，纯 Godot 原生 API 实现，零外部插件依赖。

#region Public Build API
## 执行原生 .pck 分包切片构建并输出至目标目录，返回构建摘要字典。
static func build_packs(
	out_dir: String = "res://build/addressables_pck",
	release_seq: int = 1,
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR
) -> Dictionary:
	var audit: Dictionary = AddressableAnalyzer.analyze_project(groups_dir)
	if not bool(audit.get("ok", false)):
		return {"ok": false, "error": "Dependency audit failed with %d error(s)" % int(audit.get("error_count", 0))}

	var catalog: AddressableCatalog = AddressableCatalog.new()
	if not catalog.load_from_file(AddressableEnums.RUNTIME_CATALOG_PATH):
		return {"ok": false, "error": "Failed to load compiled runtime_catalog.json"}

	var abs_out: String = ProjectSettings.globalize_path(out_dir)
	var packs_abs: String = abs_out.path_join("packs")
	DirAccess.make_dir_recursive_absolute(packs_abs)

	var group_files: Dictionary = AddressableCatalogCompiler.collect_pack_files_by_group(groups_dir)
	var manifest_packs: Array[Dictionary] = []
	for gid: String in catalog.get_all_groups():
		var meta: Dictionary = catalog.get_group_meta(gid)
		if bool(meta.get("ship_in_base", false)):
			continue
		var files: PackedStringArray = group_files.get(gid, PackedStringArray()) as PackedStringArray
		if files.is_empty():
			continue
		var pack_meta: Dictionary = _pack_single_group(gid, files, meta, packs_abs, release_seq)
		if not bool(pack_meta.get("ok", false)):
			return pack_meta
		manifest_packs.append(pack_meta["entry"] as Dictionary)

	var manifest: Dictionary = {
		"schema_version": 1,
		"build_id": "native_pck",
		"platform": OS.get_name().to_lower(),
		"release_seq": maxi(1, release_seq),
		"packs": manifest_packs,
	}
	var manifest_abs: String = abs_out.path_join("manifest.json")
	var fa: FileAccess = FileAccess.open(manifest_abs, FileAccess.WRITE)
	if fa == null:
		return {"ok": false, "error": "Cannot write manifest.json"}
	fa.store_string(JSON.stringify(manifest, "\t") + "\n")
	fa.close()
	return {"ok": true, "pack_count": manifest_packs.size(), "manifest_path": manifest_abs}
#endregion


#region Internal Packing Helpers
static func _pack_single_group(
	gid: String,
	files: PackedStringArray,
	meta: Dictionary,
	packs_abs: String,
	seq: int
) -> Dictionary:
	var tmp_pck: String = packs_abs.path_join(gid + ".tmp.pck")
	var packer: PCKPacker = PCKPacker.new()
	if packer.pck_start(tmp_pck) != OK:
		return {"ok": false, "error": "PCKPacker start failed: " + tmp_pck}
	for vpath: String in files:
		_add_file_with_imports(packer, vpath)
	if packer.flush() != OK:
		return {"ok": false, "error": "PCKPacker flush failed: " + gid}

	var raw_bytes: PackedByteArray = FileAccess.get_file_as_bytes(tmp_pck)
	var sha_hex: String = _sha256_hex(raw_bytes)
	var ca_name: String = "%s_%s.pck" % [gid, sha_hex.substr(0, 8)]
	var final_pck: String = packs_abs.path_join(ca_name)
	if FileAccess.file_exists(final_pck):
		DirAccess.remove_absolute(final_pck)
	DirAccess.rename_absolute(tmp_pck, final_pck)
	return {
		"ok": true,
		"entry": {
			"id": gid,
			"file": "packs/" + ca_name,
			"sha256": sha_hex,
			"size": raw_bytes.size(),
			"seq": maxi(1, seq),
			"stage": str(meta.get("stage", "on_demand")),
			"restart_required": bool(meta.get("restart_required", false)),
			"deps": meta.get("deps", []),
		},
	}


static func _add_file_with_imports(packer: PCKPacker, vpath: String) -> void:
	if FileAccess.file_exists(vpath):
		packer.add_file(vpath, vpath)
	var import_meta: String = vpath + ".import"
	if not FileAccess.file_exists(import_meta):
		return
	packer.add_file(import_meta, import_meta)
	var text: String = FileAccess.get_file_as_string(import_meta)
	var regex: RegEx = RegEx.new()
	regex.compile('"(res://\\.godot/imported/[^"]+)"')
	for m: RegExMatch in regex.search_all(text):
		var imp_file: String = m.get_string(1)
		if FileAccess.file_exists(imp_file):
			packer.add_file(imp_file, imp_file)


static func _sha256_hex(payload: PackedByteArray) -> String:
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not payload.is_empty():
		ctx.update(payload)
	return ctx.finish().hex_encode()
#endregion
