@tool
class_name EnvSettingsGateway
extends RefCounted

## EditorSettings、ProjectSettings 与统一工具链路径解析网关

const KEY_ANDROID_SDK: String = "export/android/android_sdk_path"
const KEY_JAVA_SDK: String = "export/android/java_sdk_path"
const KEY_DEBUG_KEYSTORE: String = "export/android/debug_keystore"
const KEY_ETC2_ASTC: String = "rendering/textures/vram_compression/import_etc2_astc"


static func legacy_keystore_path() -> String:
	return EnvHostProfile.home_dir().path_join(".android/debug.keystore")


static func is_etc2_astc_enabled() -> bool:
	return bool(ProjectSettings.get_setting(KEY_ETC2_ASTC, false))


static func read_editor_setting(key: String) -> String:
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if es.has_setting(key):
			return str(es.get_setting(key)).strip_edges().replace("\\", "/")
	return ""


static func detect_default_paths(
	contract: EnvSyncContract,
	lock_data: Dictionary = {},
	explicit_root: String = ""
) -> EnvSyncPaths:
	var root: String = _detect_toolchain_root(lock_data, explicit_root)
	var tag: String = contract.git_tag if contract != null and not contract.git_tag.is_empty() else "4.7.1-stable"
	var shield_dir: String = str(lock_data.get("shield_templates_dir", "")).strip_edges().replace("\\", "/")
	if shield_dir.is_empty() or shield_dir.contains("godot-tools/shield-templates"):
		shield_dir = ProjectSettings.globalize_path("res://build/templates").path_join(tag)
	return EnvSyncPaths.create(
		_detect_android_sdk(root, lock_data),
		_detect_java_sdk(lock_data),
		_detect_godot_src(root, contract, lock_data),
		root,
		shield_dir,
		_detect_keystore(root, lock_data),
		_detect_vulkan_sdk(root, lock_data),
		_detect_shield_key(lock_data)
	)


static func sync_settings_and_lock(contract: EnvSyncContract, paths: EnvSyncPaths) -> PackedStringArray:
	var logs := PackedStringArray()
	var keystore: String = paths.resolved_keystore_path()

	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if not paths.android_sdk_path.is_empty() and es.has_setting(KEY_ANDROID_SDK):
			es.set_setting(KEY_ANDROID_SDK, paths.android_sdk_path)
			logs.append("[Config] Set android_sdk_path = " + paths.android_sdk_path)
		if not paths.java_sdk_path.is_empty() and es.has_setting(KEY_JAVA_SDK):
			es.set_setting(KEY_JAVA_SDK, paths.java_sdk_path)
			logs.append("[Config] Set java_sdk_path = " + paths.java_sdk_path)
		if FileAccess.file_exists(keystore) and es.has_setting(KEY_DEBUG_KEYSTORE):
			es.set_setting(KEY_DEBUG_KEYSTORE, keystore)
			logs.append("[Config] Linked debug_keystore = " + keystore)

	if not is_etc2_astc_enabled():
		ProjectSettings.set_setting(KEY_ETC2_ASTC, true)
		ProjectSettings.save()
		logs.append("[Config] Enabled " + KEY_ETC2_ASTC)

	if EnvLockStore.save_lock(contract, paths):
		logs.append("[Lock] Saved version lock -> " + contract.template_version)
	return logs


static func _detect_toolchain_root(lock_data: Dictionary, explicit_root: String) -> String:
	var clean_explicit: String = explicit_root.strip_edges().replace("\\", "/")
	if not clean_explicit.is_empty():
		return clean_explicit
	var locked: String = str(lock_data.get("toolchain_root", "")).strip_edges().replace("\\", "/")
	if not locked.is_empty():
		return locked
	return EnvHostProfile.default_toolchain_root()


static func _detect_android_sdk(root: String, lock_data: Dictionary) -> String:
	var home: String = EnvHostProfile.home_dir()
	var explicit: Array[String] = [
		read_editor_setting(KEY_ANDROID_SDK),
		str(lock_data.get("android_sdk_path", "")),
		OS.get_environment("ANDROID_HOME"),
		OS.get_environment("ANDROID_SDK_ROOT"),
	]
	for e: String in explicit:
		var v: String = e.strip_edges().replace("\\", "/")
		if not v.is_empty():
			return v
	var probe_dirs: Array[String] = [root.path_join("android-sdk")]
	if EnvHostProfile.is_windows():
		probe_dirs.append(OS.get_environment("LOCALAPPDATA").replace("\\", "/").path_join("Android/Sdk"))
	elif EnvHostProfile.is_macos():
		probe_dirs.append(home.path_join("Library/Android/sdk"))
	else:
		probe_dirs.append(home.path_join("Android/Sdk"))
	for d: String in probe_dirs:
		if not d.is_empty() and DirAccess.dir_exists_absolute(d):
			return d
	return root.path_join("android-sdk")


static func _detect_java_sdk(lock_data: Dictionary) -> String:
	var explicit: Array[String] = [
		read_editor_setting(KEY_JAVA_SDK),
		str(lock_data.get("java_sdk_path", "")),
		OS.get_environment("JAVA_HOME"),
	]
	for e: String in explicit:
		var v: String = e.strip_edges().replace("\\", "/")
		if not v.is_empty():
			return v
	var candidates: Array[String] = (
		[
			"C:/Program Files/Microsoft/jdk-17",
			"C:/Program Files/Eclipse Adoptium/jdk-17",
			"C:/Program Files/Android/Android Studio/jbr",
		]
		if EnvHostProfile.is_windows()
		else [
			"/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home",
			"/usr/local/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home",
			"/Applications/Android Studio.app/Contents/jbr/Contents/Home",
		]
	)
	for c: String in candidates:
		if DirAccess.dir_exists_absolute(c):
			return c
	return ""


static func _detect_godot_src(root: String, contract: EnvSyncContract, lock_data: Dictionary) -> String:
	var locked: String = str(lock_data.get("godot_src_path", "")).strip_edges().replace("\\", "/")
	if not locked.is_empty():
		return locked
	var tag: String = contract.git_tag if contract != null and not contract.git_tag.is_empty() else "4.7.1-stable"
	var managed_src: String = root.path_join("godot-src").path_join(tag)
	if DirAccess.dir_exists_absolute(managed_src):
		return managed_src
	if contract != null:
		var legacy_src: String = contract.default_godot_src_dir()
		if DirAccess.dir_exists_absolute(legacy_src):
			return legacy_src
	return managed_src


static func _detect_keystore(root: String, lock_data: Dictionary) -> String:
	var managed: String = root.path_join("keystores/debug.keystore")
	if FileAccess.file_exists(managed):
		return managed
	var from_lock: String = str(lock_data.get("keystore_path", "")).strip_edges().replace("\\", "/")
	if not from_lock.is_empty():
		return from_lock
	var from_ed: String = read_editor_setting(KEY_DEBUG_KEYSTORE)
	if not from_ed.is_empty():
		return from_ed
	var legacy: String = legacy_keystore_path()
	if FileAccess.file_exists(legacy):
		return legacy
	return managed


static func _detect_vulkan_sdk(root: String, lock_data: Dictionary) -> String:
	if not EnvHostProfile.needs_vulkan_sdk():
		return ""
	var from_lock: String = str(lock_data.get("vulkan_sdk_path", "")).strip_edges().replace("\\", "/")
	if not from_lock.is_empty():
		return from_lock
	var managed: String = EnvHostProfile.latest_subdir(root.path_join("vulkan-sdk"))
	if not managed.is_empty():
		return managed
	var env_vk: String = OS.get_environment("VULKAN_SDK").strip_edges()
	if not env_vk.is_empty() and DirAccess.dir_exists_absolute(env_vk):
		return env_vk
	var legacy: String = EnvHostProfile.latest_subdir(EnvHostProfile.home_dir().path_join("VulkanSDK"))
	if not legacy.is_empty():
		return legacy
	return root.path_join("vulkan-sdk")


static func _detect_shield_key(lock_data: Dictionary) -> String:
	var from_lock: String = str(lock_data.get("shield_key_path", "")).strip_edges().replace("\\", "/")
	if not from_lock.is_empty():
		return from_lock
	var env_key: String = OS.get_environment("SHIELD_KEY_FILE").strip_edges().replace("\\", "/")
	if not env_key.is_empty():
		return env_key
	return EnvShieldKeyService.default_key_path()
