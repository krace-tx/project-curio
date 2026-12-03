@tool
class_name EnvSyncContract
extends RefCounted

## 引擎版本与工具链依赖契约

const DEFAULT_COMPILE_SDK: int = 36
const DEFAULT_TARGET_SDK: int = 36
const DEFAULT_MIN_SDK: int = 24
const DEFAULT_BUILD_TOOLS: String = "36.1.0"
const DEFAULT_NDK_VERSION: String = "29.0.14206865"
const DEFAULT_JAVA_VERSION: int = 17
const DEFAULT_CMAKE_VERSION: String = "3.22.1"

var major: int = 4
var minor: int = 7
var patch: int = 0
var status: String = "stable"
var template_version: String = ""
var git_tag: String = ""
var templates_root: String = ""
var template_dir: String = ""
var compile_sdk: int = DEFAULT_COMPILE_SDK
var target_sdk: int = DEFAULT_TARGET_SDK
var min_sdk: int = DEFAULT_MIN_SDK
var build_tools: String = DEFAULT_BUILD_TOOLS
var ndk_version: String = DEFAULT_NDK_VERSION
var java_version: int = DEFAULT_JAVA_VERSION
var cmake_version: String = DEFAULT_CMAKE_VERSION
var source: String = "fallback"


func version_core() -> String:
	return "%d.%d.%d" % [major, minor, patch] if patch > 0 else "%d.%d" % [major, minor]


func default_godot_src_dir() -> String:
	return OS.get_environment("HOME").path_join("Code/godot-" + version_core())


func android_package_for(component_id: StringName) -> String:
	match component_id:
		&"android_platform":
			return "platforms;android-%d" % compile_sdk
		&"build_tools":
			return "build-tools;%s" % build_tools
		&"android_ndk":
			return "ndk;%s" % ndk_version
		&"android_cmake":
			return "cmake;%s" % cmake_version
	return ""


func to_dict() -> Dictionary:
	return {
		"major": major,
		"minor": minor,
		"patch": patch,
		"status": status,
		"template_version": template_version,
		"git_tag": git_tag,
		"templates_root": templates_root,
		"template_dir": template_dir,
		"compile_sdk": compile_sdk,
		"target_sdk": target_sdk,
		"min_sdk": min_sdk,
		"build_tools": build_tools,
		"ndk_version": ndk_version,
		"java_version": java_version,
		"cmake_version": cmake_version,
		"source": source,
	}
