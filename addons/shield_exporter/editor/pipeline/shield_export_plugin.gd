@tool
class_name ShieldExportPlugin
extends EditorExportPlugin

## Godot EditorExportPlugin 宿主适配钩子。[br]
##
## [b]核心流程：[/b][br]
## 1. 在 `_export_begin` 采集跨平台导出预设与 Android/macOS 签名参数组装 [ShieldExportSession] 并执行前检；[br]
## 2. 在 `_export_end` 触发加密构建、安全审计与六端产物注入替换，结束后释放会话引用。


#region 常量与内部成员

## 注册到 Godot 导出管线的唯一插件标识名。
const PLUGIN_NAME: String = "ShieldArchiveExporter"

## 持有两阶段加密导出流程编排器。
var _pipeline: ShieldExportPipeline = null

## 暂存单次导出在 _export_begin 与 _export_end 之间的会话上下文。
var _session: ShieldExportSession = null


## 初始化导出插件适配器，支持注入自定义流程编排器。
func _init(pipeline: ShieldExportPipeline = null) -> void:
	_pipeline = pipeline if pipeline != null else ShieldExportPipeline.new()

#endregion


#region EditorExportPlugin 生命周期钩子

## 返回导出插件名称供 Godot 导出器注册识别。
func _get_name() -> String:
	return PLUGIN_NAME


## 声明支持全部导出平台，确保 iOS 工程生成收尾钩子在归档前按时回调。
func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform != null


## 向各平台导出预设面板注入 shield/* 强类型配置项。
func _get_export_options(_platform: EditorExportPlatform) -> Array[Dictionary]:
	return ShieldExportOptions.build_option_list()


## 导出启动阶段采集预设选项组装会话对象，启用时委托编排器执行前检。
func _export_begin(features: PackedStringArray, is_debug: bool, path: String, _flags: int) -> void:
	_session = _build_session(features, is_debug, path)
	if _session.is_active():
		_ensure_pipeline().run_preflight(_session)


## iOS 工程写出完毕且尚未执行 xcodebuild 归档前提前完成加密底包替换，兼容直出 .ipa 与一键真机运行。
func _end_generate_apple_embedded_project(_path: String, _will_build_archive: bool) -> void:
	if _session != null and _session.is_active() and _session.platform_tag == "ios":
		_ensure_pipeline().run_finalize(_session)
		_session = null


## 导出收尾阶段触发加密构建、安全审计与平台产物替换，并在结束后清空会话引用。
func _export_end() -> void:
	if _session != null and _session.is_active():
		_ensure_pipeline().run_finalize(_session)
	_session = null


## 惰性初始化流程编排器，防止编辑器热重载 @tool 脚本后已有实例出现空引用。
func _ensure_pipeline() -> ShieldExportPipeline:
	if _pipeline == null:
		_pipeline = ShieldExportPipeline.new()
	return _pipeline

#endregion


#region 会话上下文构建

## 采集当前导出预设全部关键配置并构建强类型会话对象。
func _build_session(features: PackedStringArray, is_debug: bool, path: String) -> ShieldExportSession:
	var session: ShieldExportSession = ShieldExportSession.new()
	session.features = features
	session.is_debug = is_debug
	session.target_path_raw = path
	session.platform_tag = ShieldExportSession.detect_platform_tag(features)
	session.enabled = _opt_bool(ShieldExportOptions.OPT_ENABLE, true)
	session.embed_pck = _opt_bool("binary_format/embed_pck", false)
	session.custom_template_release = _opt_str("custom_template/release", "")
	session.macos_codesign_identity = _opt_str("codesign/identity", "")
	session.android_signed = _opt_bool("package/signed", true)
	session.android_keystore_path = _opt_str("keystore/debug" if is_debug else "keystore/release", "")
	session.android_keystore_user = _opt_str("keystore/debug_user" if is_debug else "keystore/release_user", "")
	session.android_keystore_password = _opt_str("keystore/debug_password" if is_debug else "keystore/release_password", "")
	session.key_rel = _opt_str(ShieldExportOptions.OPT_KEY_FILE, ShieldExportOptions.DEFAULT_KEY_REL)
	session.policy_rel = _opt_str(ShieldExportOptions.OPT_POLICY_FILE, ShieldExportOptions.DEFAULT_POLICY_REL)
	session.map_rel = _opt_str(ShieldExportOptions.OPT_MAP_OUTPUT, ShieldExportOptions.DEFAULT_MAP_REL)
	session.patch_seq = maxi(0, _opt_int(ShieldExportOptions.OPT_PATCH_SEQ, 0))
	session.enable_pack_slicing = _opt_bool(ShieldExportOptions.OPT_ENABLE_PACK_SLICING, false)
	session.slice_dir_rel = _opt_str(ShieldExportOptions.OPT_SLICE_OUTPUT_DIR, ShieldExportOptions.DEFAULT_SLICE_DIR_REL)
	session.cdn_mirror = _opt_str(ShieldExportOptions.OPT_CDN_MIRROR, "").strip_edges()
	session.only_modules = _opt_str(ShieldExportOptions.OPT_ONLY_MODULES, "").strip_edges()
	session.slice_plan_rel = _opt_str(ShieldExportOptions.OPT_SLICE_PLAN_FILE, ShieldExportOptions.DEFAULT_SLICE_PLAN_REL).strip_edges()
	session.pin_map_rel = _opt_str(ShieldExportOptions.OPT_PIN_MAP_FILE, "").strip_edges()
	return session


## 安全读取布尔类型导出选项，缺失时返回默认值。
func _opt_bool(key: String, fallback: bool) -> bool:
	var raw: Variant = get_option(key)
	if raw == null:
		return fallback
	return bool(raw)


## 安全读取字符串类型导出选项，缺失时返回默认值。
func _opt_str(key: String, fallback: String) -> String:
	var raw: Variant = get_option(key)
	if raw == null:
		return fallback
	return str(raw)


## 安全读取整型导出选项，缺失时返回默认值。
func _opt_int(key: String, fallback: int) -> int:
	var raw: Variant = get_option(key)
	if raw == null:
		return fallback
	return int(raw)

#endregion
