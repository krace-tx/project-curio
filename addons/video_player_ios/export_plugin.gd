@tool
extends EditorPlugin

## iOS 原生 AVPlayer 视频插件编辑器装配入口。[br]
##
## [b]核心流程：[/b][br]
## 1. 启用插件时向 Godot 导出器注册 [IOSVideoExportPlugin]；[br]
## 2. iOS 导出开始阶段通过官方 Apple Embedded 接口注入静态库、系统框架与 `-ObjC` 链接参数；[br]
## 3. Xcode 工程生成完毕后向 `dummy.cpp` 写入 `register_avplayer_types` 与 `unregister_avplayer_types` 注册调用。


## 当前挂载到 Godot 导出器的 iOS 视频导出插件实例。
var _export_plugin: IOSVideoExportPlugin = null


## 进入编辑器场景树时注册 iOS 视频导出插件。
func _enter_tree() -> void:
	_export_plugin = IOSVideoExportPlugin.new()
	add_export_plugin(_export_plugin)


## 退出编辑器场景树时注销并释放导出插件引用。
func _exit_tree() -> void:
	if _export_plugin != null:
		remove_export_plugin(_export_plugin)
		_export_plugin = null


## 基于 Godot 4.7 官方 Apple Embedded 导出接口注入 AVPlayer 静态库与初始化钩子的导出插件。
class IOSVideoExportPlugin extends EditorExportPlugin:
	## 导出插件标识名。
	const PLUGIN_NAME: String = "AVPlayer"

	## 预编译 iOS 真机静态库资源路径。
	const STATIC_LIB_RES: String = "res://addons/video_player_ios/godot_video_player.a"

	## AVPlayer 依赖的 iOS 系统框架列表。
	const SYSTEM_FRAMEWORKS: PackedStringArray = [
		"AVFoundation.framework",
		"AVKit.framework",
		"CoreMedia.framework",
		"UIKit.framework",
	]

	## `dummy.cpp` 初始化函数签名锚点。
	const INIT_HOOK_ANCHOR: String = "void godot_apple_embedded_plugins_initialize() {"

	## `dummy.cpp` 反初始化函数签名锚点。
	const DEINIT_HOOK_ANCHOR: String = "void godot_apple_embedded_plugins_deinitialize() {"

	## 标记本次 iOS 导出是否已成功注入静态库，供 Xcode 工程收尾钩子复用。
	var _injected_for_export: bool = false


	## 返回导出插件名称供 Godot 导出器识别。
	func _get_name() -> String:
		return PLUGIN_NAME


	## 限定插件仅作用于 iOS 导出平台。
	func _supports_platform(platform: EditorExportPlatform) -> bool:
		if platform is EditorExportPlatformIOS:
			return true
		if platform != null and platform.has_method("get_os_name"):
			return platform.get_os_name() == "iOS"
		return false


	## 在 iOS 导出启动阶段注入静态库、系统框架与 `-ObjC` 链接参数。
	func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		_injected_for_export = false
		if not features.has("ios"):
			return
		if not _has_registration_entry(STATIC_LIB_RES):
			push_warning("AVPlayer static library missing register_avplayer_types; rebuild via addons/video_player_ios/build_ios.sh.")
			return

		add_apple_embedded_platform_project_static_lib(ProjectSettings.globalize_path(STATIC_LIB_RES))
		for framework_name: String in SYSTEM_FRAMEWORKS:
			add_apple_embedded_platform_framework("/System/Library/Frameworks/" + framework_name)
		add_apple_embedded_platform_linker_flags("-ObjC")
		_injected_for_export = true


	## 在 Xcode 工程文件写出完毕且尚未执行归档前，向 `dummy.cpp` 写入插件注册与反注册调用。
	func _end_generate_apple_embedded_project(path: String, _will_build_archive: bool) -> void:
		if not _injected_for_export:
			return
		var dummy_cpp_path: String = _resolve_dummy_cpp_path(path)
		if not _inject_plugin_hooks(dummy_cpp_path):
			push_warning("AVPlayer failed to wire initialization hooks into: " + dummy_cpp_path)


	## 导出结束时复位单次会话状态标志。
	func _export_end() -> void:
		_injected_for_export = false


	## 检查静态库文件是否存在且导出 `register_avplayer_types` 入口符号，避免 ASCII 解码在空字节截断。
	func _has_registration_entry(binary_path: String) -> bool:
		if not FileAccess.file_exists(binary_path):
			return false
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(binary_path)
		var needle: PackedByteArray = "register_avplayer_types".to_ascii_buffer()
		var limit: int = bytes.size() - needle.size()
		if limit < 0:
			return false
		var first: int = needle[0]
		var pos: int = bytes.find(first, 0)
		while pos >= 0 and pos <= limit:
			if bytes.slice(pos, pos + needle.size()) == needle:
				return true
			pos = bytes.find(first, pos + 1)
		return false


	## 根据导出目标路径推导生成的 Xcode 工程内部 `dummy.cpp` 磁盘绝对路径。
	func _resolve_dummy_cpp_path(export_path: String) -> String:
		var abs_path: String = export_path
		if not abs_path.is_absolute_path():
			abs_path = ProjectSettings.globalize_path("res://").path_join(export_path)
		return abs_path.get_basename().path_join("dummy.cpp")


	## 以幂等方式向 `dummy.cpp` 写入 C 链接声明与初始化回调。
	func _inject_plugin_hooks(dummy_cpp_path: String) -> bool:
		if not FileAccess.file_exists(dummy_cpp_path):
			return false
		var text: String = FileAccess.get_file_as_string(dummy_cpp_path)
		if text.contains("register_avplayer_types();"):
			return true
		if not text.contains(INIT_HOOK_ANCHOR) or not text.contains(DEINIT_HOOK_ANCHOR):
			return false

		var decl_block: String = (
			"// Plugin: AVPlayer\n"
			+ "extern \"C\" void register_avplayer_types();\n"
			+ "extern \"C\" void unregister_avplayer_types();\n\n"
		)
		text = text.replace(INIT_HOOK_ANCHOR, decl_block + INIT_HOOK_ANCHOR + "\n\tregister_avplayer_types();")
		text = text.replace(DEINIT_HOOK_ANCHOR, DEINIT_HOOK_ANCHOR + "\n\tunregister_avplayer_types();")

		var writer: FileAccess = FileAccess.open(dummy_cpp_path, FileAccess.WRITE)
		if writer == null:
			return false
		writer.store_string(text)
		writer.close()
		return true
