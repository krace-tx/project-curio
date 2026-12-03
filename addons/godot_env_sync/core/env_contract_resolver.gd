@tool
class_name EnvContractResolver
extends RefCounted

## 从当前引擎模板包、本地源码或远程发布标签动态解析工具链版本契约


static func resolve_current_contract(godot_src_path: String = "", allow_network: bool = false) -> EnvSyncContract:
	var ver_info: Dictionary = Engine.get_version_info()
	var contract := EnvSyncContract.new()
	contract.major = int(ver_info.get("major", 4))
	contract.minor = int(ver_info.get("minor", 7))
	contract.patch = int(ver_info.get("patch", 0))
	contract.status = str(ver_info.get("status", "stable"))

	var ver_core: String = contract.version_core()
	contract.template_version = "%s.%s" % [ver_core, contract.status]
	contract.git_tag = "%s-%s" % [ver_core, contract.status]
	contract.templates_root = get_export_templates_root()
	contract.template_dir = contract.templates_root.path_join(contract.template_version)

	var zip_gradle: String = _read_gradle_from_zip(contract.template_dir.path_join("android_source.zip"))
	if not zip_gradle.is_empty():
		_parse_config_gradle(zip_gradle, contract)
		contract.source = "android_source.zip"
		return contract

	var local_gradle: String = _read_local_gradle(godot_src_path)
	if not local_gradle.is_empty():
		_parse_config_gradle(local_gradle, contract)
		contract.source = "godot_src"
		return contract

	if allow_network:
		var remote_gradle: String = _fetch_remote_config_gradle(contract.git_tag)
		if not remote_gradle.is_empty():
			_parse_config_gradle(remote_gradle, contract)
			contract.source = "github_tag"

	return contract


static func get_export_templates_root() -> String:
	if Engine.is_editor_hint() and EditorInterface.get_editor_paths() != null:
		var data_dir: String = EditorInterface.get_editor_paths().get_data_dir()
		if not data_dir.is_empty():
			return data_dir.path_join("export_templates")
	var os_name: String = OS.get_name()
	if os_name == "macOS":
		return OS.get_environment("HOME").path_join("Library/Application Support/Godot/export_templates")
	if os_name == "Windows":
		return OS.get_environment("APPDATA").path_join("Godot/export_templates")
	return OS.get_environment("HOME").path_join(".local/share/godot/export_templates")


static func _read_gradle_from_zip(zip_path: String) -> String:
	if not FileAccess.file_exists(zip_path):
		return ""
	var zr := ZIPReader.new()
	if zr.open(zip_path) != OK:
		return ""
	var result: String = ""
	for entry: String in zr.get_files():
		if entry == "config.gradle" or entry.ends_with("/config.gradle"):
			result = zr.read_file(entry).get_string_from_utf8()
			break
	zr.close()
	return result


static func _read_local_gradle(godot_src_path: String) -> String:
	if godot_src_path.is_empty():
		return ""
	var local_gradle: String = godot_src_path.path_join("platform/android/java/app/config.gradle")
	if not FileAccess.file_exists(local_gradle):
		return ""
	var f := FileAccess.open(local_gradle, FileAccess.READ)
	return f.get_as_text() if f != null else ""


static func _fetch_remote_config_gradle(git_tag: String) -> String:
	var url: String = "https://raw.githubusercontent.com/godotengine/godot/%s/platform/android/java/app/config.gradle" % git_tag
	var out: Array = []
	var code: int = OS.execute("curl", PackedStringArray(["-fsSL", "--max-time", "8", url]), out, true)
	return str(out[0]) if code == 0 and not out.is_empty() else ""


static func _parse_config_gradle(text: String, contract: EnvSyncContract) -> void:
	var v_compile: String = _extract_group(text, "compileSdk\\s*:\\s*(\\d+)")
	if not v_compile.is_empty():
		contract.compile_sdk = int(v_compile)
	var v_target: String = _extract_group(text, "targetSdk\\s*:\\s*(\\d+)")
	if not v_target.is_empty():
		contract.target_sdk = int(v_target)
	var v_min: String = _extract_group(text, "minSdk\\s*:\\s*(\\d+)")
	if not v_min.is_empty():
		contract.min_sdk = int(v_min)
	var v_bt: String = _extract_group(text, "buildTools\\s*:\\s*['\"]([^'\"]+)['\"]")
	if not v_bt.is_empty():
		contract.build_tools = v_bt
	var v_ndk: String = _extract_group(text, "ndkVersion\\s*:\\s*['\"]([^'\"]+)['\"]")
	if not v_ndk.is_empty():
		contract.ndk_version = v_ndk
	var v_java: String = _extract_group(text, "VERSION_(\\d+)")
	if not v_java.is_empty():
		contract.java_version = int(v_java)


static func _extract_group(text: String, pattern: String) -> String:
	var rx := RegEx.new()
	if rx.compile(pattern) != OK:
		return ""
	var m: RegExMatch = rx.search(text)
	return m.get_string(1) if m != null else ""
