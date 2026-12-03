@tool
class_name EnvSyncReport
extends RefCounted

## 环境巡检快照、组件状态与版本漂移模型

enum Status {
	READY,
	MISSING,
	OUTDATED,
	OPTIONAL,
}

enum Action {
	NONE,
	ENABLE_ASTC,
	INSTALL_TEMPLATES,
	INSTALL_JDK,
	INSTALL_CMDLINE,
	INSTALL_ANDROID_PKG,
	CREATE_KEYSTORE,
	INSTALL_MSVC,
	INSTALL_SCONS,
	INSTALL_MINGW,
	INSTALL_EMSCRIPTEN,
	INSTALL_VULKAN_SDK,
	SYNC_GODOT_SRC,
	SETUP_SHIELD_KEY,
	BUILD_SHIELD_MACOS,
	BUILD_SHIELD_WINDOWS,
	BUILD_SHIELD_LINUX,
	BUILD_SHIELD_ANDROID,
	BUILD_SHIELD_IOS,
	BUILD_SHIELD_WEB,
}


class ComponentItem extends RefCounted:
	var group: String = ""
	var id: StringName = &""
	var title: String = ""
	var required_version: String = ""
	var status: Status = Status.MISSING
	var path: String = ""
	var action: Action = Action.NONE

	static func create(
		p_group: String,
		p_id: StringName,
		p_title: String,
		p_required: String,
		p_status: Status,
		p_path: String,
		p_action: Action
	) -> ComponentItem:
		var item := ComponentItem.new()
		item.group = p_group
		item.id = p_id
		item.title = p_title
		item.required_version = p_required
		item.status = p_status
		item.path = p_path
		item.action = p_action
		return item

	func is_ready() -> bool:
		return status == Status.READY

	func needs_attention() -> bool:
		return status == Status.MISSING or status == Status.OUTDATED

	func is_actionable() -> bool:
		return action != Action.NONE


class DriftState extends RefCounted:
	var has_lock: bool = false
	var locked_version: String = ""
	var current_version: String = ""
	var version_changed: bool = false
	var ndk_changed: bool = false
	var lock_data: Dictionary = {}


var contract: EnvSyncContract = null
var paths: EnvSyncPaths = null
var drift: DriftState = null
var items: Array[ComponentItem] = []
var missing_count: int = 0
var all_required_ready: bool = true


func is_synced() -> bool:
	var version_drifted: bool = drift != null and drift.version_changed
	return all_required_ready and not version_drifted and missing_count == 0
