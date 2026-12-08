@tool
class_name ShieldExportSession
extends RefCounted

## 单次导出任务上下文对象，集中持有本次预设参数、平台特征标签、前检标志与目标产物路径推导能力。[br]
##
## [b]核心职责：[/b][br]
## 1. 承载当前导出预设的加密开关、签名凭据、策略路径与分包切片配置快照；[br]
## 2. 按六端平台标签与目标产物扩展名统一推导磁盘绝对路径、`.spck` 临时路径与 `.app` 内部包路径；[br]
## 3. 作为前检与后处理阶段间的只读契约，确保熔断清理与部署策略共享一致路径语义。


#region 会话配置与运行状态

## 当前导出预设是否启用 Shield 加密替换流水线。
var enabled: bool = true

## 对应 Godot 预设 binary_format/embed_pck，仅对 Windows 与 Linux 生效；为 true 时将加密 .spck 与 16 字节动态尾标追加至可执行文件末尾，为 false 时覆写同目录外置 .pck。
var embed_pck: bool = false

## 锁存 _export_begin 前检结果；因 Godot 的 _export_begin 无返回值无法中止原生导出，此处标记用于在 _export_end 决定继续加密替换还是触发 Fail-Closed 熔断并删除明文包。
var preflight_ok: bool = false

## 由导出 features 归一化解析的目标平台标识，用于定向校验对应平台模板清单。
var platform_tag: String = ""

## 本次导出的平台特征标签快照。
var features: PackedStringArray = PackedStringArray()

## Godot 传入的目标产物原始导出路径。
var target_path_raw: String = ""

## 导出预设配置的定制发布模板路径，为空时前检直接失败，防止官方模板无法识别加密 .spck。
var custom_template_release: String = ""

## macOS 导出预设的代码签名身份，空字符串表示沿用 ad-hoc 签名。
var macos_codesign_identity: String = ""

## 本次导出是否属于 Godot 调试构建。
var is_debug: bool = false

## Android 导出预设是否启用 APK 或 AAB 自动签名。
var android_signed: bool = true

## Android 导出预设配置的签名密钥库文件路径，留空时回退编辑器调试密钥库。
var android_keystore_path: String = ""

## Android 导出预设配置的签名密钥别名。
var android_keystore_user: String = ""

## Android 导出预设配置的签名密钥口令。
var android_keystore_password: String = ""

## 团队离线主密钥相对路径。
var key_rel: String = ShieldExportOptions.DEFAULT_KEY_REL

## 混淆与热更权限策略文件相对路径。
var policy_rel: String = ShieldExportOptions.DEFAULT_POLICY_REL

## 本次构建加密符号映射表输出相对路径。
var map_rel: String = ShieldExportOptions.DEFAULT_MAP_REL

## 归档序列号，0 代表底包，大于 0 代表递增热更补丁包。
var patch_seq: int = 0

## 是否启用自动分包切片与热更清单签发。
var enable_pack_slicing: bool = false

## 分包切片与签名清单产物输出目录相对路径。
var slice_dir_rel: String = ShieldExportOptions.DEFAULT_SLICE_DIR_REL

## 可选主 CDN 镜像基础地址。
var cdn_mirror: String = ""

## 可选定向切片模块白名单，逗号分隔模块 ID，留空表示全量切片。
var only_modules: String = ""

## 寻址分包插件生成的切片计划相对路径。
var slice_plan_rel: String = ShieldExportOptions.DEFAULT_SLICE_PLAN_REL

## 可选历史版本符号映射锚定文件相对路径。
var pin_map_rel: String = ""

#endregion


#region 平台识别与路径推导

## 判断当前会话是否启用加密管线且目标导出路径有效。
func is_active() -> bool:
	return enabled and not target_path_raw.is_empty()


## 返回工程根目录对应的磁盘绝对路径。
func resolve_project_root() -> String:
	return ProjectSettings.globalize_path("res://")


## 将目标产物路径归一化为磁盘绝对路径，兼容相对工程根目录的配置。
func resolve_abs_target() -> String:
	if target_path_raw.is_absolute_path():
		return target_path_raw
	return resolve_project_root().path_join(target_path_raw)


## 返回不含扩展名的目标产物绝对路径前缀。
func _resolve_base_stem() -> String:
	return resolve_abs_target().get_basename()


## 推导本次加密构建产出的临时 .spck 归档绝对路径。
func resolve_spck_path() -> String:
	return _resolve_base_stem() + ".spck"


## 推导分包切片与签名清单产物目录的绝对路径。
func resolve_slice_dir() -> String:
	var rel: String = slice_dir_rel.strip_edges()
	if rel.is_empty():
		rel = ShieldExportOptions.DEFAULT_SLICE_DIR_REL
	if rel.is_absolute_path():
		return rel
	return resolve_project_root().path_join(rel)


## 推导同目录明文 .pck 归档绝对路径。
func resolve_sibling_pck_path() -> String:
	return _resolve_base_stem() + ".pck"


## 推导 macOS .app 应用包内部资源归档绝对路径，优先对齐 Info.plist 的 CFBundleExecutable 名称。
func resolve_app_pck_path() -> String:
	var abs_target: String = resolve_abs_target()
	var res_dir: String = abs_target.path_join("Contents/Resources")
	var bundle_exec: String = _read_macos_bundle_executable(abs_target)
	if not bundle_exec.is_empty():
		return res_dir.path_join(bundle_exec + ".pck")

	var existing: PackedStringArray = _scan_dir_pck_files(res_dir)
	if not existing.is_empty():
		return existing[0]

	var app_name: String = abs_target.get_file().get_basename()
	return res_dir.path_join(app_name + ".pck")


## 列出 macOS .app 应用包内全部潜在明文 .pck 路径，供 Fail-Closed 熔断彻底清理。
func list_app_pck_paths() -> PackedStringArray:
	var abs_target: String = resolve_abs_target()
	var res_dir: String = abs_target.path_join("Contents/Resources")
	var paths: PackedStringArray = _scan_dir_pck_files(res_dir)
	var primary: String = resolve_app_pck_path()
	if not primary.is_empty() and not paths.has(primary):
		paths.append(primary)
	return paths


## 从 macOS 应用包 Info.plist 解析 CFBundleExecutable 主可执行程序名称。
func _read_macos_bundle_executable(app_abs_path: String) -> String:
	var plist_path: String = app_abs_path.path_join("Contents/Info.plist")
	if not FileAccess.file_exists(plist_path):
		return ""
	var text: String = FileAccess.get_file_as_string(plist_path)
	var key_token: String = "<key>CFBundleExecutable</key>"
	var key_idx: int = text.find(key_token)
	if key_idx < 0:
		return ""
	var open_tag: String = "<string>"
	var start_idx: int = text.find(open_tag, key_idx + key_token.length())
	if start_idx < 0:
		return ""
	start_idx += open_tag.length()
	var end_idx: int = text.find("</string>", start_idx)
	if end_idx < 0:
		return ""
	return text.substr(start_idx, end_idx - start_idx).strip_edges()


## 扫描宿主磁盘指定目录下所有顶层 .pck 文件绝对路径，供编辑器导出后处理与熔断清理使用。
func _scan_dir_pck_files(dir_abs: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if not DirAccess.dir_exists_absolute(dir_abs):
		return result
	var dir: DirAccess = DirAccess.open(dir_abs)
	if dir == null:
		return result
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not entry.begins_with(".") and not dir.current_is_dir() and entry.ends_with(".pck"):
			result.append(dir_abs.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()
	return result


## 判断目标导出产物是否为已生成的 macOS .app 目录包。
func is_macos_app_bundle() -> bool:
	var abs_target: String = resolve_abs_target()
	return abs_target.ends_with(".app") and DirAccess.dir_exists_absolute(abs_target)


## 判断目标导出产物是否为 Android 平台的 `.apk` 或 `.aab` 归档包。
func is_android_archive_target() -> bool:
	if platform_tag != "android":
		return false
	var lower: String = resolve_abs_target().to_lower()
	return lower.ends_with(".apk") or lower.ends_with(".aab")


## 判断当前目标是否为 Windows 或 Linux 开启 embed_pck 的桌面单文件内嵌构建；macOS 走 .app 目录注入，不走可执行文件尾标追加。
func is_desktop_embed_target() -> bool:
	var is_desktop_bin: bool = platform_tag == "windows" or platform_tag == "linuxbsd"
	return is_desktop_bin and embed_pck


## 将 Godot 导出 features 列表映射为六端统一平台标签，供 doctor 定向核验模板清单。
static func detect_platform_tag(p_features: PackedStringArray) -> String:
	if p_features.has("windows"):
		return "windows"
	if p_features.has("macos"):
		return "macos"
	if p_features.has("android"):
		return "android"
	if p_features.has("ios"):
		return "ios"
	if p_features.has("web"):
		return "web"
	if p_features.has("linuxbsd") or p_features.has("linux") or p_features.has("bsd"):
		return "linuxbsd"
	return ""

#endregion
