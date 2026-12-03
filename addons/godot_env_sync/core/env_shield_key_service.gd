@tool
class_name EnvShieldKeyService
extends RefCounted

## Shield 离线主密钥格式校验、文件或 Base64 导入与跨平台生成脚本构建服务

const REQUIRED_KEYS: PackedStringArray = ["root_seed", "ed25519_seed", "ed25519_pubkey", "build_seed"]
const HEX_CHARS: String = "0123456789abcdefABCDEF"


static func default_key_path() -> String:
	return ProjectSettings.globalize_path("res://build/master.skey").replace("\\", "/")


static func is_valid_key_file(key_path: String) -> bool:
	var clean: String = key_path.strip_edges().replace("\\", "/")
	if clean.is_empty() or not FileAccess.file_exists(clean):
		return false
	var f: FileAccess = FileAccess.open(clean, FileAccess.READ)
	if f == null:
		return false
	return is_valid_key_text(f.get_as_text())


static func is_valid_key_text(raw_text: String) -> bool:
	var found: Dictionary = {}
	for raw_line: String in raw_text.split("\n"):
		var line: String = raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var eq: int = line.find("=")
		if eq <= 0:
			continue
		var k: String = line.substr(0, eq).strip_edges()
		var v: String = line.substr(eq + 1).strip_edges()
		if REQUIRED_KEYS.has(k) and _is_hex_64(v):
			found[k] = true
	return found.size() == REQUIRED_KEYS.size()


static func import_from_file(src_path: String, dst_path: String) -> Dictionary:
	var clean_src: String = src_path.strip_edges().replace("\\", "/")
	var clean_dst: String = dst_path.strip_edges().replace("\\", "/")
	if clean_src.is_empty() or not FileAccess.file_exists(clean_src):
		return {"ok": false, "error": "Source key file not found"}
	var rf: FileAccess = FileAccess.open(clean_src, FileAccess.READ)
	if rf == null:
		return {"ok": false, "error": "Failed to read source key file"}
	var content: String = rf.get_as_text()
	rf.close()
	return _validate_and_write(content, clean_dst)


static func import_from_content(raw_input: String, dst_path: String) -> Dictionary:
	var trimmed: String = raw_input.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "error": "Key content is empty"}
	var content: String = trimmed
	if not is_valid_key_text(content):
		var compact: String = trimmed.replace("\n", "").replace("\r", "").replace(" ", "")
		if _looks_like_base64(compact):
			var decoded: PackedByteArray = Marshalls.base64_to_raw(compact)
			if not decoded.is_empty():
				content = decoded.get_string_from_utf8()
	return _validate_and_write(content, dst_path.strip_edges().replace("\\", "/"))


static func build_generate_cmd(dst_path: String) -> String:
	var clean_dst: String = dst_path.strip_edges().replace("\\", "/")
	if clean_dst.is_empty():
		clean_dst = default_key_path()
	var project_root: String = ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/")
	var cli_src: String = project_root.path_join("addons/shield_exporter/native/shield-cli")
	var cli_build: String = project_root.path_join("build/shield-cli")
	var gen_dir: String = project_root.path_join("addons/shield_exporter/native/godot-module/shield/generated")
	if EnvHostProfile.is_windows():
		var cli_exe: String = cli_build.path_join("Release/shield-cli.exe")
		var cli_alt: String = cli_build.path_join("shield-cli.exe")
		return "\n".join([
			"$ErrorActionPreference = 'Stop'",
			"New-Item -ItemType Directory -Force -Path '%s' | Out-Null" % clean_dst.get_base_dir(),
			"$cli = if (Test-Path '%s') { '%s' } elseif (Test-Path '%s') { '%s' } else { '' }" % [cli_exe, cli_exe, cli_alt, cli_alt],
			"if ([string]::IsNullOrEmpty($cli)) {",
			"  Write-Output '[Build] Building shield-cli...'",
			"  cmake -S '%s' -B '%s' -DCMAKE_BUILD_TYPE=Release" % [cli_src, cli_build],
			"  cmake --build '%s' --config Release --target shield-cli" % cli_build,
			"  $cli = if (Test-Path '%s') { '%s' } else { '%s' }" % [cli_exe, cli_exe, cli_alt],
			"}",
			"Write-Output '[Keygen] Generating master.skey...'",
			"& $cli keygen --out '%s' --codegen '%s'" % [clean_dst, gen_dir],
			"Write-Output '[Done] Shield master key ready -> %s'" % clean_dst,
		])
	var cli_bin: String = cli_build.path_join("shield-cli")
	return "\n".join([
		"set -e",
		"mkdir -p \"%s\"" % clean_dst.get_base_dir(),
		"if [ ! -x \"%s\" ]; then" % cli_bin,
		"  echo '[Build] Building shield-cli...'",
		"  cmake -S \"%s\" -B \"%s\" -DCMAKE_BUILD_TYPE=Release" % [cli_src, cli_build],
		"  cmake --build \"%s\" --config Release --target shield-cli -j4" % cli_build,
		"fi",
		"echo '[Keygen] Generating master.skey...'",
		"\"%s\" keygen --out \"%s\" --codegen \"%s\"" % [cli_bin, clean_dst, gen_dir],
		"echo '[Done] Shield master key ready -> %s'" % clean_dst,
	])


static func _validate_and_write(content: String, clean_dst: String) -> Dictionary:
	if clean_dst.is_empty():
		return {"ok": false, "error": "Target key path is empty"}
	if not is_valid_key_text(content):
		return {"ok": false, "error": "Invalid key format"}
	var parent_dir: String = clean_dst.get_base_dir()
	if not parent_dir.is_empty() and not DirAccess.dir_exists_absolute(parent_dir):
		var mk_err: Error = DirAccess.make_dir_recursive_absolute(parent_dir)
		if mk_err != OK:
			return {"ok": false, "error": "Failed to create directory"}
	var wf: FileAccess = FileAccess.open(clean_dst, FileAccess.WRITE)
	if wf == null:
		return {"ok": false, "error": "Failed to write key file"}
	wf.store_string(content.strip_edges() + "\n")
	wf.close()
	return {"ok": true, "error": "", "path": clean_dst}


static func _is_hex_64(val: String) -> bool:
	if val.length() != 64:
		return false
	for i: int in range(val.length()):
		if HEX_CHARS.find(val[i]) < 0:
			return false
	return true


static func _looks_like_base64(val: String) -> bool:
	if val.length() < 16 or (val.length() % 4) != 0:
		return false
	for i: int in range(val.length()):
		var c: int = val.unicode_at(i)
		var ok: bool = (
			(c >= 65 and c <= 90)
			or (c >= 97 and c <= 122)
			or (c >= 48 and c <= 57)
			or c == 43
			or c == 47
			or c == 61
		)
		if not ok:
			return false
	return true
