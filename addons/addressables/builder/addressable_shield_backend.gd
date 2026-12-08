@tool
class_name AddressableShieldBackend
extends RefCounted

## Shield 加密分包构建后端，通过标准 slice_plan.json 驱动外部 shield-cli 产出加密 .spck 与签名清单。
##
## 定位：在不引入编译期类名硬耦合的前提下探测本地 shield-cli 工具链并执行混淆切片与 Ed25519 验签。
## 核心流程：审计门禁前检 -> 探测 shield-cli 与 master.skey -> 调用 slice --slice-plan -> 调用 verify-manifest。
## 依赖边界：归属 addons/addressables/builder，通过进程命令行与 slice_plan.json 解耦加密插件。

#region Public Build API
## 判断当前工程是否已就绪 Shield 命令行工具与离线根密钥。
static func is_available() -> bool:
	var root: String = ProjectSettings.globalize_path("res://")
	return not _resolve_cli_bin(root).is_empty() and FileAccess.file_exists(root.path_join("build/master.skey"))


## 执行全工程四趟混淆并按 slice_plan.json 切出加密 base.spck、packs/*.spck 与签名清单。
static func build_encrypted_packs(
	out_dir_rel: String = "build/patch_release",
	release_seq: int = 1,
	pin_map_rel: String = "",
	groups_dir: String = AddressableEnums.DEFAULT_GROUPS_DIR
) -> Dictionary:
	var audit: Dictionary = AddressableAnalyzer.analyze_project(groups_dir)
	if not bool(audit.get("ok", false)):
		return {"ok": false, "error": "Dependency audit blocked build with %d error(s)" % int(audit.get("error_count", 0))}

	var root: String = ProjectSettings.globalize_path("res://").trim_suffix("/")
	var bin_path: String = _resolve_cli_bin(root)
	var key_path: String = root.path_join("build/master.skey")
	if bin_path.is_empty() or not FileAccess.file_exists(key_path):
		return {"ok": false, "error": "Missing shield-cli binary or build/master.skey"}

	var out_abs: String = out_dir_rel if out_dir_rel.is_absolute_path() else root.path_join(out_dir_rel)
	var plan_abs: String = ProjectSettings.globalize_path(AddressableEnums.SLICE_PLAN_PATH)
	var settings: AddressableSettings = AddressableSettings.load_or_default()
	var args: PackedStringArray = _build_slice_args(root, key_path, out_abs, plan_abs, release_seq, pin_map_rel, settings)

	var slice_out: Array = []
	var rc: int = OS.execute(bin_path, args, slice_out, true)
	var stdout_str: String = "\n".join(PackedStringArray(slice_out)).strip_edges()
	if rc != 0:
		return {"ok": false, "error": stdout_str}

	var ver_args: PackedStringArray = PackedStringArray([
		"verify-manifest",
		"--key", key_path,
		"--in", out_abs.path_join("manifest.json"),
		"--sig", out_abs.path_join("manifest.sig"),
		"--packs-dir", out_abs.path_join("packs"),
	])
	var ver_out: Array = []
	if OS.execute(bin_path, ver_args, ver_out, true) != 0:
		return {"ok": false, "error": "\n".join(PackedStringArray(ver_out)).strip_edges()}

	return {"ok": true, "output_dir": out_abs, "summary": stdout_str}
#endregion


#region Internal CLI Helpers
static func _resolve_cli_bin(root: String) -> String:
	var suffix: String = ".exe" if OS.get_name() == "Windows" else ""
	for rel: String in ["build/shield-cli/shield-cli" + suffix, "build/shield-cli/Release/shield-cli" + suffix]:
		var cand: String = root.path_join(rel)
		if FileAccess.file_exists(cand):
			return cand
	return ""


static func _build_slice_args(
	root: String,
	key_path: String,
	out_abs: String,
	plan_abs: String,
	release_seq: int,
	pin_map_rel: String,
	settings: AddressableSettings
) -> PackedStringArray:
	var args: PackedStringArray = PackedStringArray([
		"slice",
		"--key", key_path,
		"--in", root,
		"--out-dir", out_abs,
		"--slice-plan", plan_abs,
		"--platform", OS.get_name().to_lower(),
		"--release-seq", str(maxi(1, release_seq)),
		"--map-out", root.path_join("build/shield.map"),
	])
	var ignore_abs: String = _prepare_effective_ignore_file(root, plan_abs)
	if not ignore_abs.is_empty():
		args.append_array(["--ignore-file", ignore_abs])
	var policy_abs: String = root.path_join("addons/shield_exporter/native/profiles/default_policy.toml")
	if FileAccess.file_exists(policy_abs):
		args.append_array(["--policy", policy_abs])
	var lex_abs: String = root.path_join("addons/shield_exporter/native/profiles/poison_lexicons")
	if DirAccess.dir_exists_absolute(lex_abs):
		args.append_array(["--lexicons", lex_abs])
	if not pin_map_rel.is_empty():
		var pin_abs: String = pin_map_rel if pin_map_rel.is_absolute_path() else root.path_join(pin_map_rel)
		if FileAccess.file_exists(pin_abs):
			args.append_array(["--pin-map", pin_abs])
	if not settings.remote_cdn_url.strip_edges().is_empty():
		args.append_array(["--cdn-mirror", settings.remote_cdn_url.strip_edges()])
	return args


static func _prepare_effective_ignore_file(root: String, plan_abs: String) -> String:
	var base_ignore: String = root.path_join(".exportignore")
	if not FileAccess.file_exists(base_ignore):
		return ""
	if not FileAccess.file_exists(plan_abs):
		return base_ignore
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(plan_abs))
	if not (parsed is Dictionary):
		return base_ignore

	var whitelists: PackedStringArray = PackedStringArray()
	var groups: Variant = (parsed as Dictionary).get("groups", [])
	if groups is Array:
		for raw_g: Variant in groups as Array:
			if not (raw_g is Dictionary):
				continue
			var g: Dictionary = raw_g as Dictionary
			for raw_p: Variant in (g.get("prefixes", []) as Array):
				var p: String = str(raw_p).trim_prefix("res://")
				if p.begins_with("src/test/") and not whitelists.has(p):
					whitelists.append(p)
			for raw_f: Variant in (g.get("files", []) as Array):
				var f: String = str(raw_f).trim_prefix("res://")
				if f.begins_with("src/test/") and not whitelists.has(f):
					whitelists.append(f)

	if whitelists.is_empty():
		return base_ignore

	var lines: PackedStringArray = PackedStringArray([
		FileAccess.get_file_as_string(base_ignore).trim_suffix("\n"),
		"",
		"[all]",
	])
	for wl: String in whitelists:
		lines.append("!" + wl)
	lines.append_array([
		"src/**/native/",
		"src/**/*.cpp",
		"src/**/*.h",
		"src/**/*.hpp",
		"*.md",
		"*.py",
		"*.pyc",
		"*.blend",
		"*.blend1",
		"*.pmx",
		"*.psd",
		"",
	])
	var derived_abs: String = root.path_join("build/addressables.exportignore")
	DirAccess.make_dir_recursive_absolute(derived_abs.get_base_dir())
	var fa: FileAccess = FileAccess.open(derived_abs, FileAccess.WRITE)
	if fa == null:
		return base_ignore
	fa.store_string("\n".join(lines))
	fa.close()
	return derived_abs
#endregion
