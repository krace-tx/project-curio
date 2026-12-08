@tool
class_name AddressableCatalogCompiler
extends RefCounted

## 寻址分组配置编译器，产出运行时寻址目录、加密切片计划与强类型地址常量脚本。
##
## 定位：读取 res://addressables/groups/ 下的分组资源，展开目录通配规则并执行单一归属裁决与内存实时预览。
## 核心流程：load_all_groups -> 展开文件与校验冲突 -> 写出 runtime_catalog.json、slice_plan.json 与 address_keys.gd。
## 依赖边界：归属 addons/addressables/builder，仅在编辑器与构建期运行，零外部业务依赖。

#region Constants
## 目录展开时跳过的文件后缀集合。
const _IGNORED_EXTS: PackedStringArray = [
	"uid", "import", "remap", "md", "cpp", "h", "hpp", "c", "o", "a", "dylib", "dll", "so",
	"py", "pyc", "blend", "blend1", "pmx", "psd",
]
#endregion


#region Group Discovery & Persistence
## 递归扫描配置目录加载全部已定义的 AddressableGroup 资源实例。
static func load_all_groups(groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR) -> Array[AddressableGroup]:
	var out: Array[AddressableGroup] = []
	if not DirAccess.dir_exists_absolute(groups_dir):
		return out
	var dir: DirAccess = DirAccess.open(groups_dir)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fname: String = dir.get_next()
	while not fname.is_empty():
		if not fname.begins_with(".") and fname.ends_with(".tres"):
			var full_path: String = groups_dir.path_join(fname)
			var grp: AddressableGroup = ResourceLoader.load(full_path, "", ResourceLoader.CACHE_MODE_REPLACE) as AddressableGroup
			if grp != null and not grp.group_id.strip_edges().is_empty():
				out.append(grp)
		fname = dir.get_next()
	dir.list_dir_end()
	out.sort_custom(func(a: AddressableGroup, b: AddressableGroup) -> bool:
		return a.group_id < b.group_id
	)
	return out


## 将单个分组资源持久化保存至配置目录。
static func save_group(
	group: AddressableGroup,
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR
) -> Error:
	if group == null or group.group_id.strip_edges().is_empty():
		return ERR_INVALID_PARAMETER
	if not DirAccess.dir_exists_absolute(groups_dir):
		DirAccess.make_dir_recursive_absolute(groups_dir)
	var save_path: String = groups_dir.path_join(group.group_id.strip_edges() + ".tres")
	return ResourceSaver.save(group, save_path)


## 判断指定目录内是否包含至少一个可导出的有效资源或脚本文件。
static func dir_has_exportable_files(dir_path: String) -> bool:
	var norm: String = dir_path if dir_path.ends_with("/") else dir_path + "/"
	var files: PackedStringArray = PackedStringArray()
	_walk_folder_files(norm, PackedStringArray(), files)
	return not files.is_empty()


## 判断目标单文件或目录在过滤条件内是否包含 GDScript 脚本文件。
static func path_contains_scripts(vpath: String, include_exts_csv: String = "") -> bool:
	var clean: String = vpath.strip_edges()
	if clean.is_empty():
		return false
	var abs_p: String = ProjectSettings.globalize_path(clean.trim_suffix("/"))
	var is_dir: bool = clean.ends_with("/") or DirAccess.dir_exists_absolute(abs_p)
	if not is_dir:
		return _is_script_ext(clean)
	var temp_entry: AddressableEntry = AddressableEntry.new()
	temp_entry.include_extensions = include_exts_csv
	var files: PackedStringArray = PackedStringArray()
	_walk_folder_files(clean if clean.ends_with("/") else clean + "/", temp_entry.parse_extension_filters(), files)
	for fp: String in files:
		if _is_script_ext(fp):
			return true
	return false
#endregion


#region Live Editor Preview & Pack File Collection
## 在内存中实时展开全部分组文件归属与字节统计，不依赖磁盘缓存且在策略报错时仍保留完整视图。
static func preview_groups(groups: Array[AddressableGroup]) -> Dictionary:
	var folder_rules: Array[Dictionary] = []
	var exact_claims: Dictionary = {}
	var dummy_errs: Array[Dictionary] = []
	for grp: AddressableGroup in groups:
		if grp != null and not grp.group_id.strip_edges().is_empty():
			_collect_group_slice_spec(grp, folder_rules, exact_claims, dummy_errs)

	folder_rules.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["prefix"]).length() > str(b["prefix"]).length()
	)
	var buckets: Dictionary = {}
	var total_files: int = 0
	var total_bytes: int = 0

	for path_var: Variant in exact_claims.keys():
		var vpath: String = str(path_var)
		var claim: Dictionary = exact_claims[vpath] as Dictionary
		var grp: AddressableGroup = claim["group"] as AddressableGroup
		var entry: AddressableEntry = claim["entry"] as AddressableEntry
		var rec: Dictionary = _make_preview_record(entry.address_key, vpath, grp, entry.labels)
		_push_bucket(buckets, grp.group_id.strip_edges(), rec)
		total_files += 1
		total_bytes += int(rec["bytes"])

	var claimed_by_folder: Dictionary = {}
	for rule: Dictionary in folder_rules:
		var grp: AddressableGroup = rule["group"] as AddressableGroup
		var entry: AddressableEntry = rule["entry"] as AddressableEntry
		var prefix: String = str(rule["prefix"])
		var expanded: PackedStringArray = PackedStringArray()
		_walk_folder_files(prefix, entry.parse_extension_filters(), expanded)
		for fpath: String in expanded:
			if exact_claims.has(fpath) or claimed_by_folder.has(fpath):
				continue
			claimed_by_folder[fpath] = grp.group_id
			var full_key: String = _derive_folder_child_key(entry.address_key, prefix, fpath)
			var rec: Dictionary = _make_preview_record(full_key, fpath, grp, entry.labels)
			_push_bucket(buckets, grp.group_id.strip_edges(), rec)
			total_files += 1
			total_bytes += int(rec["bytes"])

	return {"buckets": buckets, "total_files": total_files, "total_bytes": total_bytes}


## 按分组归属收集全部非随包内置组的完整物理切片文件列表，包含组内脚本。
static func collect_pack_files_by_group(
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR
) -> Dictionary:
	var groups: Array[AddressableGroup] = load_all_groups(groups_dir)
	var preview: Dictionary = preview_groups(groups)
	var buckets: Dictionary = preview.get("buckets", {}) as Dictionary
	var out: Dictionary = {}
	for grp: AddressableGroup in groups:
		if grp == null or grp.ship_in_base:
			continue
		var gid: String = grp.group_id.strip_edges()
		var items: Array = buckets.get(gid, []) as Array
		var files: PackedStringArray = PackedStringArray()
		for raw: Variant in items:
			var p: String = str((raw as Dictionary).get("path", ""))
			if not p.is_empty() and not files.has(p):
				files.append(p)
		if not files.is_empty():
			out[gid] = files
	return out
#endregion


#region Compilation Pipeline
## 编译全部分组并落盘 runtime_catalog.json、slice_plan.json 与可选常量脚本，返回诊断字典。
static func compile_all(
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR,
	settings: AddressableSettings = null
) -> Dictionary:
	var cfg: AddressableSettings = settings if settings != null else AddressableSettings.load_or_default()
	var groups: Array[AddressableGroup] = load_all_groups(groups_dir)
	var error_items: Array[Dictionary] = []
	var group_meta_map: Dictionary = {}
	var slice_groups: Array[Dictionary] = []
	var folder_rules: Array[Dictionary] = []
	var exact_claims: Dictionary = {}

	for grp: AddressableGroup in groups:
		var gid: String = grp.group_id.strip_edges()
		if gid == "base":
			_add_err(error_items, "Group id cannot use reserved name base", "", gid)
			continue
		if group_meta_map.has(gid):
			_add_err(error_items, "Duplicate group id: " + gid, "", gid)
			continue
		var slice_spec: Dictionary = _collect_group_slice_spec(grp, folder_rules, exact_claims, error_items)
		slice_groups.append(slice_spec)
		group_meta_map[gid] = _build_runtime_group_meta(grp, slice_spec.get("prefixes", []))

	var entries_dict: Dictionary = _resolve_all_entries(folder_rules, exact_claims, slice_groups, error_items)
	var err_msgs: PackedStringArray = PackedStringArray()
	for it: Dictionary in error_items:
		err_msgs.append(str(it.get("message", "")))
	if not error_items.is_empty():
		return {
			"ok": false,
			"errors": err_msgs,
			"error_items": error_items,
			"group_count": groups.size(),
			"entry_count": entries_dict.size(),
		}

	var catalog_payload: Dictionary = {
		"schema_version": 1,
		"groups": group_meta_map,
		"entries": entries_dict,
	}
	var plan_payload: Dictionary = {
		"schema_version": 1,
		"catalog_virtual_path": AddressableEnums.RUNTIME_CATALOG_PATH,
		"groups": slice_groups,
	}
	_write_json_if_changed(AddressableEnums.RUNTIME_CATALOG_PATH, catalog_payload)
	_write_json_if_changed(AddressableEnums.SLICE_PLAN_PATH, plan_payload)
	if cfg.generate_keys_script and not cfg.keys_script_path.strip_edges().is_empty():
		_write_keys_script_if_changed(cfg.keys_script_path.strip_edges(), group_meta_map, entries_dict)

	return {
		"ok": true,
		"errors": err_msgs,
		"error_items": error_items,
		"group_count": groups.size(),
		"entry_count": entries_dict.size(),
		"catalog_path": AddressableEnums.RUNTIME_CATALOG_PATH,
		"slice_plan_path": AddressableEnums.SLICE_PLAN_PATH,
	}
#endregion


#region Internal Builders
static func _build_runtime_group_meta(grp: AddressableGroup, prefixes: Array) -> Dictionary:
	return {
		"stage": AddressableEnums.stage_to_string(grp.stage),
		"ship_in_base": grp.ship_in_base,
		"restart_required": grp.requires_restart_on_update(),
		"allow_scripts": grp.allows_scripts(),
		"deps": Array(grp.dependencies),
		"prefixes": prefixes,
	}


static func _collect_group_slice_spec(
	grp: AddressableGroup,
	r_folder_rules: Array[Dictionary],
	r_exact_claims: Dictionary,
	r_error_items: Array[Dictionary]
) -> Dictionary:
	var gid: String = grp.group_id.strip_edges()
	var prefixes: Array[String] = []
	var files: Array[String] = []
	for entry: AddressableEntry in grp.entries:
		if entry == null:
			continue
		var eff: String = entry.resolve_effective_path()
		if eff.is_empty():
			continue
		if entry.is_folder:
			var has_filter: bool = not entry.include_extensions.strip_edges().is_empty()
			if not has_filter and not prefixes.has(eff):
				prefixes.append(eff)
			r_folder_rules.append({"group": grp, "entry": entry, "prefix": eff, "filtered": has_filter})
		else:
			if r_exact_claims.has(eff) and str(r_exact_claims[eff]["group_id"]) != gid:
				_add_err(
					r_error_items,
					"Duplicate single-file claim on %s between %s and %s" % [eff, str(r_exact_claims[eff]["group_id"]), gid],
					eff,
					gid
				)
			r_exact_claims[eff] = {"group_id": gid, "group": grp, "entry": entry}
			if not files.has(eff):
				files.append(eff)
	return {
		"id": gid,
		"stage": AddressableEnums.stage_to_string(grp.stage),
		"ship_in_base": grp.ship_in_base,
		"restart_required": grp.requires_restart_on_update(),
		"allow_scripts": grp.allows_scripts(),
		"dependencies": Array(grp.dependencies),
		"prefixes": prefixes,
		"files": files,
	}


static func _resolve_all_entries(
	folder_rules: Array[Dictionary],
	exact_claims: Dictionary,
	r_slice_groups: Array[Dictionary],
	r_error_items: Array[Dictionary]
) -> Dictionary:
	var entries_out: Dictionary = {}
	var slice_map: Dictionary = {}
	for sg: Dictionary in r_slice_groups:
		slice_map[str(sg.get("id", ""))] = sg
	folder_rules.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["prefix"]).length() > str(b["prefix"]).length()
	)
	for path_var: Variant in exact_claims.keys():
		var vpath: String = str(path_var)
		var claim: Dictionary = exact_claims[vpath] as Dictionary
		var grp: AddressableGroup = claim["group"] as AddressableGroup
		var entry: AddressableEntry = claim["entry"] as AddressableEntry
		_register_catalog_item(entries_out, entry.address_key, vpath, grp, entry.labels, false, r_error_items)

	var claimed_by_folder: Dictionary = {}
	for rule: Dictionary in folder_rules:
		var grp: AddressableGroup = rule["group"] as AddressableGroup
		var entry: AddressableEntry = rule["entry"] as AddressableEntry
		var prefix: String = str(rule["prefix"])
		var is_filtered: bool = bool(rule.get("filtered", false))
		var expanded: PackedStringArray = PackedStringArray()
		_walk_folder_files(prefix, entry.parse_extension_filters(), expanded)
		for fpath: String in expanded:
			if exact_claims.has(fpath) or claimed_by_folder.has(fpath):
				continue
			claimed_by_folder[fpath] = grp.group_id
			if is_filtered and slice_map.has(grp.group_id.strip_edges()):
				var sg_files: Array = slice_map[grp.group_id.strip_edges()]["files"] as Array
				if not sg_files.has(fpath):
					sg_files.append(fpath)
			var full_key: String = _derive_folder_child_key(entry.address_key, prefix, fpath)
			if entries_out.has(full_key) and str(entries_out[full_key]["path"]) != fpath:
				var base_key: String = entry.address_key.strip_edges().trim_suffix("/")
				var sub_rel: String = fpath.trim_prefix(prefix)
				full_key = (base_key + "/" + sub_rel) if not base_key.is_empty() else sub_rel
			_register_catalog_item(entries_out, full_key, fpath, grp, entry.labels, true, r_error_items)
	return entries_out


static func _register_catalog_item(
	r_entries: Dictionary,
	raw_key: String,
	vpath: String,
	grp: AddressableGroup,
	entry_labels: PackedStringArray,
	from_folder_rule: bool,
	r_error_items: Array[Dictionary]
) -> void:
	var is_script: bool = _is_script_ext(vpath)
	if not grp.allows_scripts() and is_script:
		_add_err(
			r_error_items,
			"Assets-only group '%s' cannot contain script '%s'" % [grp.group_id, vpath],
			vpath,
			grp.group_id
		)
		return
	# 目录规则内的内部脚本仅参与物理分包切片与归属匹配，不膨胀运行时逻辑寻址表与常量类
	if from_folder_rule and is_script:
		return

	var clean_key: String = raw_key.strip_edges()
	if clean_key.is_empty():
		clean_key = AddressableGroup.derive_default_key(vpath, false)
	if r_entries.has(clean_key) and str(r_entries[clean_key]["path"]) != vpath:
		_add_err(
			r_error_items,
			"Address key collision '%s' between '%s' and '%s'" % [clean_key, str(r_entries[clean_key]["path"]), vpath],
			vpath,
			grp.group_id
		)
		return
	var uid_str: String = _lookup_uid_str(vpath)
	var merged_labels: Array[String] = _merge_labels(grp.default_labels, entry_labels)
	r_entries[clean_key] = {
		"path": vpath,
		"uid": uid_str,
		"group": grp.group_id.strip_edges(),
		"labels": merged_labels,
	}


static func _make_preview_record(
	raw_key: String,
	vpath: String,
	grp: AddressableGroup,
	entry_labels: PackedStringArray
) -> Dictionary:
	var clean_key: String = raw_key.strip_edges()
	if clean_key.is_empty():
		clean_key = AddressableGroup.derive_default_key(vpath, false)
	var is_script: bool = _is_script_ext(vpath)
	var merged_labels: Array[String] = _merge_labels(grp.default_labels, entry_labels)
	return {
		"key": clean_key,
		"path": vpath,
		"uid": _lookup_uid_str(vpath),
		"labels": ", ".join(PackedStringArray(merged_labels)),
		"bytes": _get_file_bytes(vpath),
		"is_script": is_script,
		"policy_error": (not grp.allows_scripts()) and is_script,
	}


static func _derive_folder_child_key(base_address_key: String, prefix: String, fpath: String) -> String:
	var sub_rel: String = fpath.trim_prefix(prefix)
	var sub_key_part: String = sub_rel if _is_script_ext(fpath) else _strip_ext(sub_rel)
	var base_key: String = base_address_key.strip_edges().trim_suffix("/")
	return (base_key + "/" + sub_key_part) if not base_key.is_empty() else sub_key_part


static func _push_bucket(r_buckets: Dictionary, gid: String, rec: Dictionary) -> void:
	var arr: Array = r_buckets.get(gid, []) as Array
	arr.append(rec)
	r_buckets[gid] = arr


static func _add_err(r_items: Array[Dictionary], msg: String, source: String, gid: String) -> void:
	r_items.append({"message": msg, "source": source, "group_id": gid})


static func _lookup_uid_str(vpath: String) -> String:
	var uid_id: int = ResourceLoader.get_resource_uid(vpath)
	return ResourceUID.id_to_text(uid_id) if uid_id != ResourceUID.INVALID_ID else ""


static func _merge_labels(group_labels: PackedStringArray, entry_labels: PackedStringArray) -> Array[String]:
	var out: Array[String] = []
	for lb: String in group_labels:
		if not lb.is_empty() and not out.has(lb):
			out.append(lb)
	for lb: String in entry_labels:
		if not lb.is_empty() and not out.has(lb):
			out.append(lb)
	return out


static func _get_file_bytes(vpath: String) -> int:
	if vpath.is_empty() or not FileAccess.file_exists(vpath):
		return 0
	var fa: FileAccess = FileAccess.open(vpath, FileAccess.READ)
	return int(fa.get_length()) if fa != null else 0


static func _is_script_ext(vpath: String) -> bool:
	return vpath.get_extension().to_lower() in ["gd", "gdc"]


static func _walk_folder_files(dir_path: String, exts: PackedStringArray, r_files: PackedStringArray) -> void:
	if not DirAccess.dir_exists_absolute(dir_path):
		return
	if FileAccess.file_exists(dir_path.path_join(".gdignore")):
		return
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var item: String = dir.get_next()
	while not item.is_empty():
		if not item.begins_with("."):
			var full: String = dir_path.path_join(item)
			if dir.current_is_dir():
				if item != "native":
					_walk_folder_files(full + "/", exts, r_files)
			elif _should_include_file(item, exts):
				r_files.append(full)
		item = dir.get_next()
	dir.list_dir_end()


static func _should_include_file(fname: String, exts: PackedStringArray) -> bool:
	if fname == "pack.json" or fname.begins_with("_doc_"):
		return false
	var ext: String = fname.get_extension().to_lower()
	if _IGNORED_EXTS.has(ext):
		return false
	if exts.is_empty():
		return true
	var dot_ext: String = "." + ext
	if exts.has("!" + dot_ext):
		return false
	var has_positive: bool = false
	for token: String in exts:
		if not token.begins_with("!"):
			has_positive = true
			if token == dot_ext:
				return true
	return not has_positive


static func _strip_ext(rel_path: String) -> String:
	var ext: String = rel_path.get_extension()
	return rel_path.trim_suffix("." + ext) if not ext.is_empty() else rel_path
#endregion


#region Idempotent Writers
static func _write_json_if_changed(vpath: String, payload: Dictionary) -> void:
	var text: String = JSON.stringify(payload, "\t") + "\n"
	_write_text_if_changed(vpath, text)


static func _write_keys_script_if_changed(vpath: String, groups: Dictionary, entries: Dictionary) -> void:
	var lines: PackedStringArray = PackedStringArray([
		"class_name AddressKeys",
		"extends RefCounted",
		"",
		"## 自动生成的寻址分包组与逻辑地址强类型常量表，请勿手动编辑。",
		"",
		"#region Group IDs",
	])
	var gkeys: Array = groups.keys()
	gkeys.sort()
	for g: Variant in gkeys:
		var gs: String = str(g)
		lines.append('const GROUP_%s: StringName = &"%s"' % [_sanitize_const_ident(gs), gs])
	lines.append("#endregion")
	lines.append("")
	lines.append("#region Entry Keys")
	var ekeys: Array = entries.keys()
	ekeys.sort()
	var used_idents: Dictionary = {}
	for k: Variant in ekeys:
		var ks: String = str(k)
		var ident: String = "KEY_" + _sanitize_const_ident(ks)
		if used_idents.has(ident):
			continue
		used_idents[ident] = true
		lines.append('const %s: StringName = &"%s"' % [ident, ks])
	lines.append("#endregion")
	lines.append("")
	_write_text_if_changed(vpath, "\n".join(lines))


static func _sanitize_const_ident(raw: String) -> String:
	var out: String = ""
	for i: int in range(raw.length()):
		var ch: String = raw[i]
		var code: int = ch.unicode_at(0)
		var is_alnum: bool = (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122)
		out += ch.to_upper() if is_alnum else "_"
	while "__" in out:
		out = out.replace("__", "_")
	out = out.trim_prefix("_").trim_suffix("_")
	if out.is_empty() or (out.unicode_at(0) >= 48 and out.unicode_at(0) <= 57):
		out = "K_" + out
	return out


static func _write_text_if_changed(vpath: String, content: String) -> void:
	var abs_p: String = ProjectSettings.globalize_path(vpath)
	if FileAccess.file_exists(abs_p) and FileAccess.get_file_as_string(abs_p) == content:
		return
	var pdir: String = abs_p.get_base_dir()
	if not DirAccess.dir_exists_absolute(pdir):
		DirAccess.make_dir_recursive_absolute(pdir)
	var fa: FileAccess = FileAccess.open(abs_p, FileAccess.WRITE)
	if fa != null:
		fa.store_string(content)
		fa.close()
#endregion
