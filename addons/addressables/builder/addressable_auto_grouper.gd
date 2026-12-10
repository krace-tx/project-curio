@tool
class_name AddressableAutoGrouper
extends RefCounted

## 支持多分组模式与四象限策略覆盖的工程自动分包推导器。
##
## 定位：按用户选定的分组模式、Local/Remote 分发位置与 Scripts/Assets 内容象限，自动推导分组资源并闭合跨包依赖。
## 核心流程：清理或读取旧组 -> 按架构规则/一级目录/二级目录/单组合并扫描 -> 应用位置与内容象限策略 -> 审计并自动连线依赖。
## 依赖边界：归属 addons/addressables/builder，纯通用目录拓扑规则推导，零特定项目路径硬编码。

#region Mode & Policy Enums
## 目录拆分分组模式。
enum GroupMode {
	ARCHITECTURE = 0, ## 按 framework / assets / game 标准分层拓扑自动拆分
	TOP_FOLDERS = 1,  ## 按扫描根下的一级子目录逐个建组
	SUB_FOLDERS = 2,  ## 按扫描根下的二级子目录逐个建组
	SINGLE_GROUP = 3, ## 将整个扫描根目录合并为单个分组
}

## 分发位置象限选择策略。
enum LocationOption {
	AUTO = 0,   ## 自动推导：framework 为 Local，其余按需模块与资源束为 Remote
	LOCAL = 1,  ## 强制设为 Local 本地首包组
	REMOTE = 2, ## 强制设为 Remote 远端分包组
}

## 内容权限象限选择策略。
enum ContentOption {
	AUTO = 0,    ## 自动探测：目录内含 gd/gdc 脚本设为 Scripts，否则设为 Assets
	SCRIPTS = 1, ## 强制设为 Scripts 允许脚本组
	ASSETS = 2,  ## 强制设为 Assets 纯资源组，多目录扫描时自动跳过纯代码目录
}
#endregion


#region Constants
## 架构模式下保留在隐式底包 base 中的共享资产子目录名。
const _BASE_ASSET_BUNDLES: PackedStringArray = ["common", "ui"]

## 架构模式下保留在隐式底包 base 中的常驻业务层目录名。
const _BASE_GAME_LAYERS: PackedStringArray = ["ui", "router", "services", "scenes", "widgets"]

## 架构模式下强制留在隐式底包 base 中不单独建组的冷启与组合根子目录名。
const _BOOT_PINNED_GAME_LAYERS: PackedStringArray = ["bootstrap", "composition"]

## 架构模式下保留在隐式底包 base 中的旧版切片基础域目录名，供历史实验室切片兼容。
const _BASE_FEATURE_DOMAINS: PackedStringArray = ["core", "lobby"]

## 架构模式下按二级子模块拆包的业务容器域目录名。
const _CONTAINER_FEATURE_DOMAINS: PackedStringArray = ["meta", "gameplay", "content"]

## 通用目录扫描跳过的非业务工程目录名。
const _SKIP_DIRS: PackedStringArray = [
	"addons", "addressables", "android", "ios", "build", "docs", "native", "app",
]

## 纯资源象限对混杂目录自动生成的脚本排除过滤串。
const _SCRIPT_EXCLUDE_FILTER: String = "!.gd,!.gdc"
#endregion


#region Public Auto-Group API
## 按选定的分组模式、位置策略与内容象限自动生成分组并闭合跨包依赖，返回构建摘要字典。
static func auto_group_project(
	scan_root: String = "res://src/",
	group_mode: int = GroupMode.ARCHITECTURE,
	location_opt: int = LocationOption.AUTO,
	content_opt: int = ContentOption.AUTO,
	include_test_slices: bool = true,
	reset_existing: bool = true,
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR
) -> Dictionary:
	var root_vpath: String = _normalize_dir(scan_root)
	if root_vpath.is_empty() or not DirAccess.dir_exists_absolute(root_vpath):
		return {"ok": false, "error": "Scan root not found: " + scan_root, "group_count": 0}

	var planned: Dictionary = {}
	if not reset_existing:
		for old_grp: AddressableGroup in AddressableCatalogCompiler.load_all_groups(groups_dir):
			planned[old_grp.group_id] = old_grp
	else:
		_clear_groups_dir(groups_dir)

	match group_mode:
		GroupMode.TOP_FOLDERS:
			_discover_top_folders(root_vpath, location_opt, content_opt, include_test_slices, planned)
		GroupMode.SUB_FOLDERS:
			_discover_sub_folders(root_vpath, location_opt, content_opt, include_test_slices, planned)
		GroupMode.SINGLE_GROUP:
			_discover_single_group(root_vpath, location_opt, content_opt, planned)
		_:
			_discover_architecture(root_vpath, location_opt, content_opt, include_test_slices, planned)
			if planned.is_empty():
				_discover_top_folders(root_vpath, location_opt, content_opt, include_test_slices, planned)

	var saved_ids: PackedStringArray = PackedStringArray()
	for gid_var: Variant in planned.keys():
		var grp: AddressableGroup = planned[gid_var] as AddressableGroup
		if grp != null and AddressableCatalogCompiler.save_group(grp, groups_dir) == OK:
			saved_ids.append(grp.group_id)

	var promoted_count: int = 0
	if location_opt == LocationOption.AUTO:
		promoted_count += _promote_boot_closure_to_local(groups_dir)
	var fix_res: Dictionary = AddressableAnalyzer.extract_shared_group(groups_dir)
	if location_opt == LocationOption.AUTO:
		promoted_count += _promote_boot_closure_to_local(groups_dir)
	var audit_res: Dictionary = AddressableAnalyzer.analyze_project(groups_dir)
	saved_ids.sort()
	return {
		"ok": bool(audit_res.get("ok", false)),
		"group_count": AddressableCatalogCompiler.load_all_groups(groups_dir).size(),
		"group_ids": saved_ids,
		"promoted_local": promoted_count,
		"fixed_dependencies": int(fix_res.get("fixed_dependencies", 0)),
		"extracted_files": int(fix_res.get("extracted_files", 0)),
		"error_count": int(audit_res.get("error_count", 0)),
		"warn_count": int(audit_res.get("warn_count", 0)),
	}
#endregion


#region Grouping Strategies
## 模式 0：按标准 framework / assets / features 架构拓扑自动推导分组，并兼容独立实验室资产目录。
static func _discover_architecture(
	root_vpath: String,
	location_opt: int,
	content_opt: int,
	include_test_slices: bool,
	r_planned: Dictionary
) -> void:
	if root_vpath.ends_with("/test/"):
		for sub_name: String in _list_subdirs(root_vpath):
			_scan_test_slice(root_vpath + sub_name + "/", sub_name, location_opt, content_opt, r_planned)
		return

	var fw_dir: String = root_vpath + "framework/"
	if content_opt != ContentOption.ASSETS and AddressableCatalogCompiler.dir_has_exportable_files(fw_dir):
		var fw_local: bool = location_opt != LocationOption.REMOTE
		var fw_grp: AddressableGroup = _ensure_group(r_planned, "framework", fw_local, true)
		fw_grp.add_or_update_path(fw_dir, true, "framework")

	_scan_arch_domain_pair(root_vpath, "", location_opt, content_opt, r_planned)
	if not include_test_slices:
		return
	var test_root: String = root_vpath + "test/"
	for sub_name: String in _list_subdirs(test_root):
		_scan_test_slice(test_root + sub_name + "/", sub_name, location_opt, content_opt, r_planned)


static func _scan_arch_domain_pair(
	base_dir: String,
	slice_prefix: String,
	location_opt: int,
	content_opt: int,
	r_planned: Dictionary
) -> void:
	var assets_dir: String = base_dir + "assets/"
	for bundle: String in _list_subdirs(assets_dir):
		var is_base_bundle: bool = _BASE_ASSET_BUNDLES.has(bundle)
		var bundle_local: bool = (
			location_opt == LocationOption.LOCAL
			or (location_opt == LocationOption.AUTO and is_base_bundle)
		)
		var gid: String = "assets_" + bundle
		var key_pref: String = (slice_prefix + "/" + bundle) if (not slice_prefix.is_empty() and r_planned.has(gid)) else bundle
		var bundle_dir: String = assets_dir + bundle + "/"
		_try_register_folder_group(r_planned, gid, bundle_dir, key_pref, [bundle], bundle_local, content_opt)

	var game_dir: String = base_dir + "game/"
	for layer: String in _list_subdirs(game_dir):
		if _BOOT_PINNED_GAME_LAYERS.has(layer):
			continue
		var layer_dir: String = game_dir + layer + "/"
		if layer == "gameplay":
			for mode_name: String in _list_subdirs(layer_dir):
				var is_core_mode: bool = (mode_name == "core")
				var mode_local: bool = (
					location_opt == LocationOption.LOCAL
					or (location_opt == LocationOption.AUTO and is_core_mode)
				)
				var mode_dir: String = layer_dir + mode_name + "/"
				_try_register_folder_group(
					r_planned, "gameplay_" + mode_name, mode_dir, "gameplay/" + mode_name, ["gameplay", mode_name], mode_local, content_opt
				)
		else:
			var layer_local: bool = (
				location_opt == LocationOption.LOCAL
				or (location_opt == LocationOption.AUTO and _BASE_GAME_LAYERS.has(layer))
			)
			var ggid: String = "game_" + layer
			var gkey: String = (slice_prefix + "/" + layer) if (not slice_prefix.is_empty() and r_planned.has(ggid)) else layer
			_try_register_folder_group(
				r_planned, ggid, layer_dir, gkey, ["game", layer], layer_local, content_opt
			)

	var features_dir: String = base_dir + "features/"
	for domain: String in _list_subdirs(features_dir):
		var is_base_domain: bool = _BASE_FEATURE_DOMAINS.has(domain)
		var dom_local: bool = (
			location_opt == LocationOption.LOCAL
			or (location_opt == LocationOption.AUTO and is_base_domain)
		)
		var domain_dir: String = features_dir + domain + "/"
		if _CONTAINER_FEATURE_DOMAINS.has(domain):
			for mod_name: String in _list_subdirs(domain_dir):
				var mod_dir: String = domain_dir + mod_name + "/"
				var key_prefix: String = domain + "/" + mod_name
				_try_register_folder_group(
					r_planned, domain + "_" + mod_name, mod_dir, key_prefix, [domain, mod_name], dom_local, content_opt
				)
		else:
			var fgid: String = "features_" + domain
			var fkey: String = (slice_prefix + "/" + domain) if (not slice_prefix.is_empty() and r_planned.has(fgid)) else domain
			_try_register_folder_group(
				r_planned, fgid, domain_dir, fkey, [domain], dom_local, content_opt
			)


static func _scan_test_slice(
	slice_dir: String,
	sub_name: String,
	location_opt: int,
	content_opt: int,
	r_planned: Dictionary
) -> void:
	if _SKIP_DIRS.has(sub_name):
		return
	if DirAccess.dir_exists_absolute(slice_dir + "assets") and (
		DirAccess.dir_exists_absolute(slice_dir + "game")
		or DirAccess.dir_exists_absolute(slice_dir + "features")
	):
		_scan_arch_domain_pair(slice_dir, sub_name, location_opt, content_opt, r_planned)
		return

	var is_local: bool = location_opt == LocationOption.LOCAL
	var pure_dirs: Array[Dictionary] = _collect_pure_asset_subdirs(slice_dir, sub_name)
	var claimed_prefixes: PackedStringArray = PackedStringArray()
	for item: Dictionary in pure_dirs:
		var p_dir: String = str(item["path"])
		claimed_prefixes.append(p_dir)
		_try_register_folder_group(
			r_planned,
			"assets_" + sub_name,
			p_dir,
			str(item["key"]),
			["test", sub_name],
			is_local,
			ContentOption.ASSETS
		)

	if content_opt == ContentOption.ASSETS:
		if _has_unclaimed_files(slice_dir, claimed_prefixes, _SCRIPT_EXCLUDE_FILTER):
			_try_register_folder_group(
				r_planned, "assets_" + sub_name, slice_dir, sub_name, ["test", sub_name], is_local, ContentOption.ASSETS
			)
	elif _has_unclaimed_files(slice_dir, claimed_prefixes, ""):
		_try_register_folder_group(
			r_planned, "test_" + sub_name, slice_dir, "test/" + sub_name, ["test", sub_name], is_local, content_opt
		)


static func _collect_pure_asset_subdirs(slice_dir: String, sub_name: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for child_name: String in _list_subdirs(slice_dir):
		if _SKIP_DIRS.has(child_name):
			continue
		var child_dir: String = slice_dir + child_name + "/"
		if not AddressableCatalogCompiler.dir_has_exportable_files(child_dir):
			continue
		if _is_pure_asset_dir(child_dir, slice_dir):
			out.append({"path": child_dir, "key": sub_name + "/" + child_name})
			continue
		for grand_name: String in _list_subdirs(child_dir):
			if _SKIP_DIRS.has(grand_name):
				continue
			var grand_dir: String = child_dir + grand_name + "/"
			if AddressableCatalogCompiler.dir_has_exportable_files(grand_dir) and _is_pure_asset_dir(grand_dir, slice_dir):
				out.append({"path": grand_dir, "key": sub_name + "/" + child_name + "/" + grand_name})
	return out


static func _is_pure_asset_dir(candidate_dir: String, module_root: String) -> bool:
	if AddressableCatalogCompiler.path_contains_scripts(candidate_dir):
		return false
	var probe_grp: AddressableGroup = AddressableGroup.new()
	probe_grp.group_id = "probe"
	var entry: AddressableEntry = probe_grp.add_or_update_path(candidate_dir, true, "probe")
	entry.include_extensions = ".tscn,.scn,.tres,.res"
	var preview: Dictionary = AddressableCatalogCompiler.preview_groups([probe_grp])
	var items: Array = (preview.get("buckets", {}) as Dictionary).get("probe", []) as Array
	for raw: Variant in items:
		var fp: String = str((raw as Dictionary).get("path", ""))
		for raw_dep: String in ResourceLoader.get_dependencies(fp):
			for tok: String in raw_dep.split("::", false):
				if tok.begins_with(module_root) and tok.get_extension().to_lower() in ["gd", "gdc"]:
					return false
	return true


static func _has_unclaimed_files(
	root_dir: String,
	claimed_prefixes: PackedStringArray,
	ext_csv: String
) -> bool:
	var probe_grp: AddressableGroup = AddressableGroup.new()
	probe_grp.group_id = "probe"
	var entry: AddressableEntry = probe_grp.add_or_update_path(root_dir, true, "probe")
	entry.include_extensions = ext_csv
	var preview: Dictionary = AddressableCatalogCompiler.preview_groups([probe_grp])
	var items: Array = (preview.get("buckets", {}) as Dictionary).get("probe", []) as Array
	for raw: Variant in items:
		var fp: String = str((raw as Dictionary).get("path", ""))
		var covered: bool = false
		for pref: String in claimed_prefixes:
			if fp.begins_with(pref):
				covered = true
				break
		if not covered:
			return true
	return false


## 模式 1：按扫描根下的一级子目录逐个生成分包组。
static func _discover_top_folders(
	root_vpath: String,
	location_opt: int,
	content_opt: int,
	include_test_slices: bool,
	r_planned: Dictionary
) -> void:
	var boot_dirs: PackedStringArray = _collect_boot_protected_dirs()
	for sub_name: String in _list_subdirs(root_vpath):
		if _SKIP_DIRS.has(sub_name):
			continue
		if sub_name == "test" and not include_test_slices:
			continue
		var sub_dir: String = root_vpath + sub_name + "/"
		if location_opt != LocationOption.LOCAL and _is_boot_protected(sub_dir, boot_dirs):
			continue
		var is_local: bool = (location_opt == LocationOption.LOCAL) or (location_opt == LocationOption.AUTO and sub_name == "framework")
		_try_register_folder_group(r_planned, sub_name, sub_dir, sub_name, [sub_name], is_local, content_opt)


## 模式 2：按扫描根下的二级子目录逐个生成 parent_child 分包组。
static func _discover_sub_folders(
	root_vpath: String,
	location_opt: int,
	content_opt: int,
	include_test_slices: bool,
	r_planned: Dictionary
) -> void:
	var boot_dirs: PackedStringArray = _collect_boot_protected_dirs()
	var is_local: bool = location_opt == LocationOption.LOCAL
	for parent_name: String in _list_subdirs(root_vpath):
		if _SKIP_DIRS.has(parent_name):
			continue
		if parent_name == "test" and not include_test_slices:
			continue
		var parent_dir: String = root_vpath + parent_name + "/"
		var child_local: bool = is_local or (location_opt == LocationOption.AUTO and parent_name == "framework")
		for child_name: String in _list_subdirs(parent_dir):
			if _SKIP_DIRS.has(child_name):
				continue
			var child_dir: String = parent_dir + child_name + "/"
			if not child_local and _is_boot_protected(child_dir, boot_dirs):
				continue
			var gid: String = parent_name + "_" + child_name
			var key_pref: String = parent_name + "/" + child_name
			_try_register_folder_group(
				r_planned, gid, child_dir, key_pref, [parent_name, child_name], child_local, content_opt
			)


## 模式 3：将整个扫描根目录合并为单个分组。
static func _discover_single_group(
	root_vpath: String,
	location_opt: int,
	content_opt: int,
	r_planned: Dictionary
) -> void:
	var trimmed: String = root_vpath.trim_prefix("res://").trim_suffix("/")
	var base_name: String = trimmed.get_file() if not trimmed.is_empty() else "main_pack"
	if base_name.is_empty() or base_name == "base" or base_name == "src":
		base_name = "content_pack"
	var boot_dirs: PackedStringArray = _collect_boot_protected_dirs()
	var must_be_local: bool = _is_boot_protected(root_vpath, boot_dirs)
	var is_local: bool = (location_opt == LocationOption.LOCAL) or (location_opt == LocationOption.AUTO and must_be_local)
	_try_register_folder_group(r_planned, base_name, root_vpath, base_name, [base_name], is_local, content_opt)
#endregion


#region Quadrant Resolution & Helpers
## 在 Location 为 Auto 时自动将被底包 base 或现有 Local 组静态强引用的目标组闭包提升为 Local。
static func _promote_boot_closure_to_local(groups_dir: String) -> int:
	var promoted_total: int = 0
	for _pass_idx: int in range(8):
		var report: Dictionary = AddressableAnalyzer.analyze_project(groups_dir)
		var to_promote: Dictionary = {}
		for raw_issue: Variant in report.get("issues", []):
			var item: Dictionary = raw_issue as Dictionary
			if str(item.get("kind", "")) == AddressableAnalyzer.KIND_REVERSE_HARD_DEP:
				var tgt_gid: String = str(item.get("target_group", ""))
				if not tgt_gid.is_empty() and tgt_gid != "base":
					to_promote[tgt_gid] = true
		if to_promote.is_empty():
			break
		var groups: Array[AddressableGroup] = AddressableCatalogCompiler.load_all_groups(groups_dir)
		var changed_in_pass: int = 0
		for grp: AddressableGroup in groups:
			if grp != null and not grp.ship_in_base and to_promote.has(grp.group_id):
				grp.ship_in_base = true
				grp.stage = AddressableEnums.BuildStage.BOOT
				grp.restart_required = true
				AddressableCatalogCompiler.save_group(grp, groups_dir)
				changed_in_pass += 1
		if changed_in_pass == 0:
			break
		promoted_total += changed_in_pass
	if promoted_total > 0:
		AddressableCatalogCompiler.compile_all(groups_dir)
	return promoted_total


## 按选定位置与内容象限校验并注册目录分组，纯资源模式下对混杂目录自动挂载非脚本后缀过滤并跳过空组。
static func _try_register_folder_group(
	r_planned: Dictionary,
	raw_gid: String,
	folder_vpath: String,
	address_key: String,
	labels: Array,
	is_local: bool,
	content_opt: int
) -> void:
	var gid: String = _sanitize_group_id(raw_gid)
	if gid.is_empty() or gid == "base":
		return
	if not AddressableCatalogCompiler.dir_has_exportable_files(folder_vpath):
		return

	var has_scripts: bool = AddressableCatalogCompiler.path_contains_scripts(folder_vpath)
	var ext_filter: String = ""
	var allow_scripts: bool = has_scripts

	if content_opt == ContentOption.SCRIPTS:
		allow_scripts = true
	elif content_opt == ContentOption.ASSETS:
		allow_scripts = false
		if has_scripts:
			ext_filter = _SCRIPT_EXCLUDE_FILTER
			if not _dir_has_filtered_files(folder_vpath, ext_filter):
				return

	var grp: AddressableGroup = _ensure_group(r_planned, gid, is_local, allow_scripts)
	for raw_lb: Variant in labels:
		_append_label(grp, str(raw_lb))
	var entry: AddressableEntry = grp.add_or_update_path(folder_vpath, true, address_key)
	if not ext_filter.is_empty():
		entry.include_extensions = ext_filter


static func _dir_has_filtered_files(folder_vpath: String, ext_csv: String) -> bool:
	var probe_grp: AddressableGroup = AddressableGroup.new()
	probe_grp.group_id = "probe"
	var entry: AddressableEntry = probe_grp.add_or_update_path(folder_vpath, true, "probe")
	entry.include_extensions = ext_csv
	var preview: Dictionary = AddressableCatalogCompiler.preview_groups([probe_grp])
	return int(preview.get("total_files", 0)) > 0


static func _ensure_group(
	r_planned: Dictionary,
	gid: String,
	is_local: bool,
	allow_scripts: bool
) -> AddressableGroup:
	if r_planned.has(gid):
		var existing: AddressableGroup = r_planned[gid] as AddressableGroup
		if allow_scripts:
			existing.content_policy = AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		return existing
	var grp: AddressableGroup = AddressableGroup.new()
	grp.group_id = gid
	grp.ship_in_base = is_local
	grp.stage = AddressableEnums.BuildStage.BOOT if is_local else AddressableEnums.BuildStage.ON_DEMAND
	grp.restart_required = is_local
	grp.content_policy = (
		AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
		if allow_scripts
		else AddressableEnums.ContentPolicy.ASSETS_ONLY
	)
	r_planned[gid] = grp
	return grp


static func _append_label(grp: AddressableGroup, label: String) -> void:
	var clean: String = label.strip_edges()
	if clean.is_empty() or grp.default_labels.has(clean):
		return
	var copy: PackedStringArray = grp.default_labels.duplicate()
	copy.append(clean)
	grp.default_labels = copy


static func _list_subdirs(dir_path: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if not DirAccess.dir_exists_absolute(dir_path) or FileAccess.file_exists(dir_path.path_join(".gdignore")):
		return out
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var item: String = dir.get_next()
	while not item.is_empty():
		if not item.begins_with(".") and dir.current_is_dir():
			if not FileAccess.file_exists(dir_path.path_join(item).path_join(".gdignore")):
				out.append(item)
		item = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


static func _clear_groups_dir(groups_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(groups_dir):
		return
	var dir: DirAccess = DirAccess.open(groups_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var fname: String = dir.get_next()
	while not fname.is_empty():
		if not fname.begins_with(".") and fname.ends_with(".tres"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(groups_dir.path_join(fname)))
		fname = dir.get_next()
	dir.list_dir_end()


static func _collect_boot_protected_dirs() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var main_scene: String = str(ProjectSettings.get_setting("application/run/main_scene", "")).strip_edges()
	if main_scene.begins_with("res://"):
		out.append(main_scene.get_base_dir() + "/")
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load("res://project.godot") == OK and cfg.has_section("autoload"):
		for key: String in cfg.get_section_keys("autoload"):
			var raw_val: String = str(cfg.get_value("autoload", key, "")).trim_prefix("*")
			if raw_val.begins_with("res://"):
				out.append(raw_val.get_base_dir() + "/")
	return out


static func _is_boot_protected(candidate_dir: String, protected_dirs: PackedStringArray) -> bool:
	for prot: String in protected_dirs:
		if prot.begins_with(candidate_dir) or candidate_dir.begins_with(prot):
			return true
	return false


static func _sanitize_group_id(raw_name: String) -> String:
	var low: String = raw_name.strip_edges().to_lower()
	var out: String = ""
	for idx: int in range(low.length()):
		var ch: String = low[idx]
		var code: int = ch.unicode_at(0)
		var ok: bool = (code >= 97 and code <= 122) or (code >= 48 and code <= 57)
		out += ch if ok else "_"
	while "__" in out:
		out = out.replace("__", "_")
	return out.trim_prefix("_").trim_suffix("_")


static func _normalize_dir(raw_path: String) -> String:
	var clean: String = raw_path.strip_edges()
	if clean.is_empty():
		return ""
	if not clean.begins_with("res://"):
		clean = "res://" + clean.trim_prefix("/")
	return clean if clean.ends_with("/") else clean + "/"
#endregion
