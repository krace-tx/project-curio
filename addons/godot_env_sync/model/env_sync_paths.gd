@tool
class_name EnvSyncPaths
extends RefCounted

## 本地工具链根目录与各组件路径配置

var toolchain_root: String = ""
var android_sdk_path: String = ""
var java_sdk_path: String = ""
var godot_src_path: String = ""
var shield_templates_dir: String = ""
var shield_key_path: String = ""
var keystore_path: String = ""
var vulkan_sdk_path: String = ""


static func create(
	android_sdk: String = "",
	java_sdk: String = "",
	godot_src: String = "",
	p_toolchain_root: String = "",
	p_shield_dir: String = "",
	p_keystore: String = "",
	p_vulkan_sdk: String = "",
	p_shield_key: String = ""
) -> EnvSyncPaths:
	var p := EnvSyncPaths.new()
	p.toolchain_root = _norm(p_toolchain_root)
	p.android_sdk_path = _norm(android_sdk)
	p.java_sdk_path = _norm(java_sdk)
	p.godot_src_path = _norm(godot_src)
	p.shield_templates_dir = _norm(p_shield_dir)
	p.shield_key_path = _norm(p_shield_key)
	p.keystore_path = _norm(p_keystore)
	p.vulkan_sdk_path = _norm(p_vulkan_sdk)
	return p


static func from_dict(data: Dictionary) -> EnvSyncPaths:
	return create(
		str(data.get("android_sdk_path", "")),
		str(data.get("java_sdk_path", "")),
		str(data.get("godot_src_path", "")),
		str(data.get("toolchain_root", "")),
		str(data.get("shield_templates_dir", "")),
		str(data.get("keystore_path", "")),
		str(data.get("vulkan_sdk_path", "")),
		str(data.get("shield_key_path", ""))
	)


func fill_missing_from(defaults: EnvSyncPaths) -> EnvSyncPaths:
	if defaults == null:
		return self
	return create(
		android_sdk_path if not android_sdk_path.is_empty() else defaults.android_sdk_path,
		java_sdk_path if not java_sdk_path.is_empty() else defaults.java_sdk_path,
		godot_src_path if not godot_src_path.is_empty() else defaults.godot_src_path,
		toolchain_root if not toolchain_root.is_empty() else defaults.toolchain_root,
		shield_templates_dir if not shield_templates_dir.is_empty() else defaults.shield_templates_dir,
		keystore_path if not keystore_path.is_empty() else defaults.keystore_path,
		vulkan_sdk_path if not vulkan_sdk_path.is_empty() else defaults.vulkan_sdk_path,
		shield_key_path if not shield_key_path.is_empty() else defaults.shield_key_path
	)


func resolved_toolchain_root() -> String:
	return toolchain_root if not toolchain_root.is_empty() else EnvHostProfile.default_toolchain_root()


func resolved_android_sdk() -> String:
	if not android_sdk_path.is_empty():
		return android_sdk_path
	return resolved_toolchain_root().path_join("android-sdk")


func resolved_godot_src(contract: EnvSyncContract) -> String:
	if not godot_src_path.is_empty():
		return godot_src_path
	var tag: String = contract.git_tag if contract != null and not contract.git_tag.is_empty() else "4.7.1-stable"
	return resolved_toolchain_root().path_join("godot-src").path_join(tag)


func resolved_shield_templates_dir(contract: EnvSyncContract) -> String:
	if not shield_templates_dir.is_empty():
		return shield_templates_dir
	var tag: String = contract.git_tag if contract != null and not contract.git_tag.is_empty() else "4.7.1-stable"
	return ProjectSettings.globalize_path("res://build/templates").path_join(tag)


func resolved_keystore_path() -> String:
	if not keystore_path.is_empty():
		return keystore_path
	return resolved_toolchain_root().path_join("keystores/debug.keystore")


func resolved_vulkan_sdk_base() -> String:
	if not vulkan_sdk_path.is_empty():
		return vulkan_sdk_path
	return resolved_toolchain_root().path_join("vulkan-sdk")


func resolved_shield_key_path() -> String:
	if not shield_key_path.is_empty():
		return shield_key_path
	return EnvShieldKeyService.default_key_path()


func to_dict() -> Dictionary:
	return {
		"toolchain_root": toolchain_root,
		"android_sdk_path": android_sdk_path,
		"java_sdk_path": java_sdk_path,
		"godot_src_path": godot_src_path,
		"shield_templates_dir": shield_templates_dir,
		"shield_key_path": shield_key_path,
		"keystore_path": keystore_path,
		"vulkan_sdk_path": vulkan_sdk_path,
	}


static func _norm(raw: String) -> String:
	return raw.strip_edges().replace("\\", "/")
