@tool
class_name EnvShieldManifestChecker
extends RefCounted

## 定制模板清单加载与指纹漂移核验器


static func fetch_expected_fingerprint(project_root: String, custom_key_path: String = "") -> Dictionary:
	var suffix: String = ".exe" if EnvHostProfile.is_windows() else ""
	var candidates: Array[String] = [
		project_root.path_join("build/shield-cli").path_join("shield-cli" + suffix),
		project_root.path_join("build/shield-cli/Release").path_join("shield-cli" + suffix),
	]
	var cli_bin: String = ""
	for cand: String in candidates:
		if FileAccess.file_exists(cand):
			cli_bin = cand
			break
	if cli_bin.is_empty():
		return {}

	var key_path: String = custom_key_path.strip_edges().replace("\\", "/")
	if key_path.is_empty():
		key_path = project_root.path_join("build/master.skey")
	if not FileAccess.file_exists(key_path):
		return {}
	var native_dir: String = project_root.path_join("addons/shield_exporter/native")
	var policy_path: String = native_dir.path_join("profiles/default_policy.toml")
	var out: Array = []
	var rc: int = OS.execute(
		cli_bin,
		PackedStringArray(["doctor", "--fingerprint-json", "--key", key_path, "--policy", policy_path, "--native-dir", native_dir]),
		out,
		true
	)
	if rc != 0 or out.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(str(out[0]).strip_edges())
	return parsed as Dictionary if parsed is Dictionary else {}


static func load_manifest(tpl_out: String) -> Dictionary:
	var mpath: String = tpl_out.path_join("shield_template.manifest.json")
	if not FileAccess.file_exists(mpath):
		return {}
	var f: FileAccess = FileAccess.open(mpath, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed as Dictionary if parsed is Dictionary else {}


static func _has_platform_artifact(plat: StringName, tpl_out: String) -> bool:
	if tpl_out.is_empty() or not DirAccess.dir_exists_absolute(tpl_out):
		return false
	match plat:
		&"macos":
			return FileAccess.file_exists(tpl_out.path_join("macos.zip")) or FileAccess.file_exists(tpl_out.path_join("godot.macos.template_release.arm64")) or FileAccess.file_exists(tpl_out.path_join("godot.macos.template_release.universal"))
		&"ios":
			return FileAccess.file_exists(tpl_out.path_join("ios.zip")) or FileAccess.file_exists(tpl_out.path_join("libgodot.xcframework/Info.plist"))
		&"windows":
			return FileAccess.file_exists(tpl_out.path_join("godot.windows.template_release.x86_64.exe"))
		&"linuxbsd":
			return FileAccess.file_exists(tpl_out.path_join("godot.linuxbsd.template_release.x86_64"))
		&"android":
			return FileAccess.file_exists(tpl_out.path_join("android_release.apk"))
		&"web":
			var dir: DirAccess = DirAccess.open(tpl_out)
			if dir == null:
				return false
			dir.list_dir_begin()
			var entry: String = dir.get_next()
			var hit: bool = false
			while not entry.is_empty():
				if not dir.current_is_dir() and entry.contains("web") and entry.ends_with(".zip"):
					hit = true
					break
				entry = dir.get_next()
			dir.list_dir_end()
			return hit
	return false


static func check_platform(
	plat: StringName,
	git_tag: String,
	tpl_out: String,
	expected_fp: Dictionary,
	manifest: Dictionary
) -> EnvSyncReport.Status:
	if not _has_platform_artifact(plat, tpl_out):
		return EnvSyncReport.Status.OPTIONAL
	if manifest.is_empty():
		return EnvSyncReport.Status.OUTDATED
	if str(manifest.get("godot_tag", "")) != git_tag:
		return EnvSyncReport.Status.OUTDATED
	if not expected_fp.is_empty():
		for k: String in ["build_id", "pubkey_sha256", "policy_sha256", "patches_sha256", "module_sha256"]:
			if str(manifest.get(k, "")) != str(expected_fp.get(k, "")):
				return EnvSyncReport.Status.OUTDATED
	var arts: Variant = manifest.get("artifacts", {})
	if not (arts is Dictionary) or not (arts as Dictionary).has(String(plat)):
		return EnvSyncReport.Status.OUTDATED
	return EnvSyncReport.Status.READY
