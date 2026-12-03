@tool
class_name EnvLockStore
extends RefCounted

## 项目本地引擎与工具链版本锁存取器

const LOCK_PATH: String = "res://.godot/godot_env_lock.json"


static func load_lock() -> Dictionary:
	if not FileAccess.file_exists(LOCK_PATH):
		return {}
	var f := FileAccess.open(LOCK_PATH, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed as Dictionary if parsed is Dictionary else {}


static func save_lock(contract: EnvSyncContract, paths: EnvSyncPaths) -> bool:
	if contract == null or paths == null:
		return false
	var dir_abs: String = ProjectSettings.globalize_path("res://.godot")
	DirAccess.make_dir_recursive_absolute(dir_abs)
	var payload: Dictionary = {
		"engine_version": contract.template_version,
		"git_tag": contract.git_tag,
		"ndk_version": contract.ndk_version,
		"compile_sdk": contract.compile_sdk,
		"build_tools": contract.build_tools,
		"java_version": contract.java_version,
		"toolchain_root": paths.resolved_toolchain_root(),
		"android_sdk_path": paths.android_sdk_path,
		"java_sdk_path": paths.java_sdk_path,
		"godot_src_path": paths.godot_src_path,
		"shield_templates_dir": paths.shield_templates_dir,
		"shield_key_path": paths.shield_key_path,
		"keystore_path": paths.keystore_path,
		"vulkan_sdk_path": paths.vulkan_sdk_path,
		"updated_at": Time.get_datetime_string_from_system(),
	}
	var f := FileAccess.open(LOCK_PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t") + "\n")
	return true


static func check_drift(contract: EnvSyncContract, lock_data: Dictionary = {}) -> EnvSyncReport.DriftState:
	var data: Dictionary = lock_data if not lock_data.is_empty() else load_lock()
	var drift := EnvSyncReport.DriftState.new()
	drift.current_version = contract.template_version if contract != null else ""
	drift.locked_version = str(data.get("engine_version", ""))
	drift.has_lock = not drift.locked_version.is_empty()
	drift.version_changed = drift.has_lock and drift.locked_version != drift.current_version
	var locked_ndk: String = str(data.get("ndk_version", ""))
	var current_ndk: String = contract.ndk_version if contract != null else ""
	drift.ndk_changed = drift.has_lock and not current_ndk.is_empty() and locked_ndk != current_ndk
	drift.lock_data = data
	return drift
