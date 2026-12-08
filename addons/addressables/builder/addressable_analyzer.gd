@tool
class_name AddressableAnalyzer
extends RefCounted

## 寻址分包依赖闭包静态审计与隐式共享资产一键抽离器。
##
## 定位：扫描全项目启动配置、场景、资源与全局类名跨文件引用关系，检出逆向硬引用、漏声明依赖与跨包重复隐式依赖。
## 核心流程：analyze_project 构建全局类表与引用闭包 -> 产出带精确文件路径的分级问题 -> extract_shared_group 自动闭合无环依赖与共享组。
## 依赖边界：归属 addons/addressables/builder，仅在编辑器与导出门禁期运行。

#region Issue Constants
## 严重错误级别，阻断正式导出构建。
const SEVERITY_ERROR: String = "ERROR"
## 架构警告级别，可通过自动抽离与连线修复。
const SEVERITY_WARN: String = "WARN"

## 底包或常驻启动包硬引用了远端按需分包资源或脚本。
const KIND_REVERSE_HARD_DEP: String = "REVERSE_HARD_DEP"
## 按需分包引用了另一按需分包资源或全局类但未声明上游依赖。
const KIND_MISSING_GROUP_DEP: String = "MISSING_GROUP_DEP"
## 两个及以上远端按需分包共同隐式引用了同一未入组资源。
const KIND_IMPLICIT_SHARED: String = "IMPLICIT_SHARED_ASSET"
#endregion


#region Public Audit API
## 执行全项目分包依赖闭包静态审计并返回包含 ok、error_count、warn_count 与 issues 的报告字典。
static func analyze_project(groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR) -> Dictionary:
	var compile_res: Dictionary = AddressableCatalogCompiler.compile_all(groups_dir)
	var issues: Array[Dictionary] = []
	if not bool(compile_res.get("ok", false)):
		for raw_err: Variant in compile_res.get("error_items", []):
			var err_item: Dictionary = raw_err as Dictionary
			issues.append({
				"severity": SEVERITY_ERROR,
				"kind": "COMPILE_ERROR",
				"source": str(err_item.get("source", "")),
				"target": "",
				"message": str(err_item.get("message", "")),
			})
		return _summarize(issues)

	var catalog: AddressableCatalog = AddressableCatalog.new()
	catalog.load_from_file(AddressableEnums.RUNTIME_CATALOG_PATH)
	var boot_groups: Dictionary = _collect_boot_groups(catalog)
	var all_files: PackedStringArray = PackedStringArray()
	_collect_project_files("res://src/", all_files)

	var re_class_decl: RegEx = RegEx.new()
	re_class_decl.compile("^\\s*class_name\\s+([A-Za-z_][A-Za-z0-9_]*)")
	var re_preload: RegEx = RegEx.new()
	re_preload.compile("(?:preload|load)\\s*\\(\\s*[\"'](res://[^\"']+)[\"']\\s*\\)")
	var re_ident: RegEx = RegEx.new()
	re_ident.compile("\\b([A-Z][A-Za-z0-9_]*)\\b")

	var class_map: Dictionary = _build_global_class_map(all_files, re_class_decl)
	_audit_boot_project_roots(catalog, boot_groups, issues)

	var ungrouped_referrers: Dictionary = {}
	var seen_edges: Dictionary = {}
	for src_path: String in all_files:
		var src_group: String = catalog.resolve_owning_group(src_path)
		var src_is_boot: bool = boot_groups.has(src_group)
		var deps: Dictionary = _extract_dependencies(src_path, class_map, re_class_decl, re_preload, re_ident)
		for tgt_var: Variant in deps.keys():
			var tgt_path: String = str(tgt_var)
			var is_symbol_ref: bool = bool(deps[tgt_path])
			_evaluate_edge(
				src_path, src_group, src_is_boot, tgt_path, is_symbol_ref,
				catalog, boot_groups, ungrouped_referrers, seen_edges, issues
			)

	_detect_implicit_shared(ungrouped_referrers, boot_groups, issues)
	return _summarize(issues)


## 将审计检出的全部跨包隐式共用资源与漏声明依赖一键抽离并自动闭合无环上游依赖。
static func extract_shared_group(
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR,
	settings: AddressableSettings = null
) -> Dictionary:
	var cfg: AddressableSettings = settings if settings != null else AddressableSettings.load_or_default()
	var report: Dictionary = analyze_project(groups_dir)
	var issues: Array = report.get("issues", [])
	var groups: Array[AddressableGroup] = AddressableCatalogCompiler.load_all_groups(groups_dir)
	var group_map: Dictionary = {}
	for g: AddressableGroup in groups:
		group_map[g.group_id] = g

	var shared_id: String = cfg.shared_group_id.strip_edges()
	if shared_id.is_empty():
		shared_id = "assets_shared"
	var shared_grp: AddressableGroup = group_map.get(shared_id) as AddressableGroup
	var extracted_count: int = 0
	var fixed_deps: int = 0

	for raw_issue: Variant in issues:
		var item: Dictionary = raw_issue as Dictionary
		var kind: String = str(item.get("kind", ""))
		if kind == KIND_IMPLICIT_SHARED:
			if shared_grp == null:
				shared_grp = _create_default_shared_group(shared_id)
				group_map[shared_id] = shared_grp
			var tgt: String = str(item.get("target", ""))
			if tgt.get_extension().to_lower() in ["gd", "gdc"]:
				shared_grp.content_policy = AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
			shared_grp.add_or_update_path(tgt, false)
			extracted_count += 1
			for ref_gid: String in item.get("referrers", PackedStringArray()):
				if _append_dep_acyclic(group_map, ref_gid, shared_id):
					fixed_deps += 1
		elif kind == KIND_MISSING_GROUP_DEP:
			var src_gid: String = str(item.get("source_group", ""))
			var tgt_gid: String = str(item.get("target_group", ""))
			if _append_dep_acyclic(group_map, src_gid, tgt_gid):
				fixed_deps += 1

	if shared_grp != null and extracted_count > 0:
		AddressableCatalogCompiler.save_group(shared_grp, groups_dir)
	for g_val: Variant in group_map.values():
		var g_obj: AddressableGroup = g_val as AddressableGroup
		if g_obj != null:
			AddressableCatalogCompiler.save_group(g_obj, groups_dir)
	AddressableCatalogCompiler.compile_all(groups_dir, cfg)
	return {"extracted_files": extracted_count, "fixed_dependencies": fixed_deps}
#endregion


#region Edge & Dependency Analysis
static func _collect_boot_groups(catalog: AddressableCatalog) -> Dictionary:
	var boot: Dictionary = {"base": true}
	for gid: String in catalog.get_all_groups():
		var meta: Dictionary = catalog.get_group_meta(gid)
		if str(meta.get("stage", "")) == "boot" and bool(meta.get("ship_in_base", false)):
			boot[gid] = true
	return boot


static func _audit_boot_project_roots(
	catalog: AddressableCatalog,
	boot_groups: Dictionary,
	r_issues: Array[Dictionary]
) -> void:
	var roots: PackedStringArray = PackedStringArray()
	for setting_key: String in ["application/run/main_scene", "application/env/registry_path"]:
		var val: String = str(ProjectSettings.get_setting(setting_key, "")).strip_edges()
		if val.begins_with("res://"):
			roots.append(val)
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load("res://project.godot") == OK and cfg.has_section("autoload"):
		for k: String in cfg.get_section_keys("autoload"):
			var raw_p: String = str(cfg.get_value("autoload", k, "")).trim_prefix("*")
			if raw_p.begins_with("res://"):
				roots.append(raw_p)
	for rp: String in roots:
		var owner_grp: String = catalog.resolve_owning_group(rp)
		if not boot_groups.has(owner_grp):
			r_issues.append({
				"severity": SEVERITY_ERROR,
				"kind": KIND_REVERSE_HARD_DEP,
				"source": "res://project.godot",
				"target": rp,
				"source_group": "base",
				"target_group": owner_grp,
				"message": "Project boot root '%s' cannot reside in on-demand group '%s'" % [rp, owner_grp],
			})


static func _evaluate_edge(
	src_path: String,
	src_group: String,
	src_is_boot: bool,
	tgt_path: String,
	is_symbol_ref: bool,
	catalog: AddressableCatalog,
	boot_groups: Dictionary,
	r_ungrouped_refs: Dictionary,
	r_seen_edges: Dictionary,
	r_issues: Array[Dictionary]
) -> void:
	if tgt_path == src_path or not tgt_path.begins_with("res://src/"):
		return
	var tgt_group: String = catalog.resolve_owning_group(tgt_path)
	if tgt_group == "base":
		if (src_is_boot or not is_symbol_ref) and catalog.get_entry(tgt_path).is_empty():
			var holders: PackedStringArray = r_ungrouped_refs.get(tgt_path, PackedStringArray()) as PackedStringArray
			if not holders.has(src_group):
				holders.append(src_group)
				r_ungrouped_refs[tgt_path] = holders
		return
	if tgt_group == src_group or boot_groups.has(tgt_group):
		return

	var edge_key: String = "%s->%s:%s" % [src_path, tgt_group, tgt_path]
	if r_seen_edges.has(edge_key):
		return
	r_seen_edges[edge_key] = true

	if src_is_boot:
		if is_symbol_ref and src_path.begins_with("res://src/test/") and "/api/" in tgt_path:
			return
		r_issues.append({
			"severity": SEVERITY_ERROR,
			"kind": KIND_REVERSE_HARD_DEP,
			"source": src_path,
			"target": tgt_path,
			"source_group": src_group,
			"target_group": tgt_group,
			"message": "Boot asset '%s' hard-references on-demand group '%s' target '%s'" % [src_path, tgt_group, tgt_path],
		})
		return

	var reachable: PackedStringArray = catalog.expand_group_dependencies(src_group)
	if not reachable.has(tgt_group):
		r_issues.append({
			"severity": SEVERITY_WARN,
			"kind": KIND_MISSING_GROUP_DEP,
			"source": src_path,
			"target": tgt_path,
			"source_group": src_group,
			"target_group": tgt_group,
			"message": "Group '%s' references '%s' in '%s' without dependency declaration" % [src_group, tgt_path, tgt_group],
		})


static func _detect_implicit_shared(
	ungrouped_refs: Dictionary,
	boot_groups: Dictionary,
	r_issues: Array[Dictionary]
) -> void:
	for tgt_var: Variant in ungrouped_refs.keys():
		var tgt: String = str(tgt_var)
		var holders: PackedStringArray = ungrouped_refs[tgt] as PackedStringArray
		var held_by_boot: bool = false
		for h: String in holders:
			if boot_groups.has(h):
				held_by_boot = true
				break
		if held_by_boot:
			continue
		if holders.size() >= 2:
			r_issues.append({
				"severity": SEVERITY_WARN,
				"kind": KIND_IMPLICIT_SHARED,
				"source": ",".join(holders),
				"target": tgt,
				"referrers": holders,
				"message": "Ungrouped asset '%s' is shared across on-demand groups: %s" % [tgt, ", ".join(holders)],
			})


static func _build_global_class_map(all_files: PackedStringArray, re_class_decl: RegEx) -> Dictionary:
	var out: Dictionary = {}
	for fp: String in all_files:
		if fp.get_extension().to_lower() != "gd" or not FileAccess.file_exists(fp):
			continue
		var fa: FileAccess = FileAccess.open(fp, FileAccess.READ)
		if fa == null:
			continue
		var scanned: int = 0
		while not fa.eof_reached() and scanned < 16:
			var line: String = fa.get_line()
			scanned += 1
			var m: RegExMatch = re_class_decl.search(line)
			if m != null:
				out[m.get_string(1)] = fp
				break
	return out


## 提取文件的全部强依赖目标字典，键为虚拟路径，值为是否为全局类名符号引用。
static func _extract_dependencies(
	vpath: String,
	class_map: Dictionary,
	re_class_decl: RegEx,
	re_preload: RegEx,
	re_ident: RegEx
) -> Dictionary:
	var out: Dictionary = {}
	var ext: String = vpath.get_extension().to_lower()
	if ext in ["tscn", "tres"]:
		for raw_dep: String in ResourceLoader.get_dependencies(vpath):
			var resolved: String = _parse_dep_token(raw_dep)
			if not resolved.is_empty():
				out[resolved] = false
		return out

	if ext != "gd" or not FileAccess.file_exists(vpath):
		return out
	var src: String = FileAccess.get_file_as_string(vpath)
	for line: String in src.split("\n"):
		var code_line: String = _strip_gd_comment(line)
		if code_line.strip_edges().is_empty():
			continue
		for m_pre: RegExMatch in re_preload.search_all(code_line):
			out[m_pre.get_string(1)] = false
		if re_class_decl.search(code_line) != null:
			continue
		var no_str: String = _strip_gd_strings(code_line)
		for m_id: RegExMatch in re_ident.search_all(no_str):
			var sym: String = m_id.get_string(1)
			if class_map.has(sym):
				var sym_path: String = str(class_map[sym])
				if sym_path != vpath and not out.has(sym_path):
					out[sym_path] = true
	return out


static func _strip_gd_comment(line: String) -> String:
	var in_s: bool = false
	var in_d: bool = false
	var esc: bool = false
	for i: int in range(line.length()):
		var ch: String = line[i]
		if esc:
			esc = false
			continue
		if ch == "\\":
			esc = true
			continue
		if ch == "'" and not in_d:
			in_s = not in_s
		elif ch == '"' and not in_s:
			in_d = not in_d
		elif ch == "#" and not in_s and not in_d:
			return line.substr(0, i)
	return line


static func _strip_gd_strings(line: String) -> String:
	var out: String = ""
	var in_s: bool = false
	var in_d: bool = false
	var esc: bool = false
	for i: int in range(line.length()):
		var ch: String = line[i]
		if esc:
			esc = false
			continue
		if ch == "\\":
			esc = true
			continue
		if ch == "'" and not in_d:
			in_s = not in_s
			out += ch
		elif ch == '"' and not in_s:
			in_d = not in_d
			out += ch
		elif not in_s and not in_d:
			out += ch
	return out


static func _parse_dep_token(raw_dep: String) -> String:
	for token: String in raw_dep.split("::", false):
		if token.begins_with("res://"):
			return token
	return ""


static func _collect_project_files(dir_path: String, r_files: PackedStringArray) -> void:
	if not DirAccess.dir_exists_absolute(dir_path) or FileAccess.file_exists(dir_path.path_join(".gdignore")):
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
					_collect_project_files(full + "/", r_files)
			elif item.get_extension().to_lower() in ["gd", "tscn", "tres"]:
				r_files.append(full)
		item = dir.get_next()
	dir.list_dir_end()


static func _create_default_shared_group(shared_id: String) -> AddressableGroup:
	var grp: AddressableGroup = AddressableGroup.new()
	grp.group_id = shared_id
	grp.stage = AddressableEnums.BuildStage.ON_DEMAND
	grp.ship_in_base = false
	grp.restart_required = false
	grp.content_policy = AddressableEnums.ContentPolicy.ASSETS_ONLY
	return grp


## 在确保不引入分组依赖环的前提下向源分组追加目标依赖。
static func _append_dep_acyclic(group_map: Dictionary, src_id: String, dep_id: String) -> bool:
	var grp: AddressableGroup = group_map.get(src_id) as AddressableGroup
	if grp == null or dep_id.is_empty() or src_id == dep_id or grp.dependencies.has(dep_id):
		return false
	if _can_reach_group(group_map, dep_id, src_id, {}):
		return false
	var copy: PackedStringArray = grp.dependencies.duplicate()
	copy.append(dep_id)
	grp.dependencies = copy
	return true


static func _can_reach_group(group_map: Dictionary, from_id: String, target_id: String, visited: Dictionary) -> bool:
	if from_id == target_id:
		return true
	if visited.has(from_id) or not group_map.has(from_id):
		return false
	visited[from_id] = true
	var grp: AddressableGroup = group_map[from_id] as AddressableGroup
	if grp == null:
		return false
	for next_id: String in grp.dependencies:
		if _can_reach_group(group_map, next_id, target_id, visited):
			return true
	return false


static func _summarize(issues: Array[Dictionary]) -> Dictionary:
	var err_cnt: int = 0
	var warn_cnt: int = 0
	for it: Dictionary in issues:
		if str(it.get("severity", "")) == SEVERITY_ERROR:
			err_cnt += 1
		else:
			warn_cnt += 1
	return {"ok": err_cnt == 0, "error_count": err_cnt, "warn_count": warn_cnt, "issues": issues}
#endregion
