@tool
class_name ShieldAndroidDeployer
extends RefCounted

## Android APK 与 AAB 加密底包注入及重签名部署器。[br]
##
## [b]核心流程：[/b][br]
## 1. 解析编辑器 Android SDK、JDK 与签名密钥库配置，安全写入一次性口令文件避免命令行泄露；[br]
## 2. 调度 `repack_android_archive.py` 剥离全部散装明文资产、无压缩写入 `assets/assets.sparsepck` 并执行页对齐与重签；[br]
## 3. 成功时清理外部残留 `.spck`，失败熔断时物理销毁未加密 `.apk`、`.aab` 与 `.idsig` 防止裸奔产物流出。


#region 常量定义

## Android 归档重打包与重签名脚本相对路径。
const REPACK_SCRIPT_REL: String = "addons/shield_exporter/native/scripts/repack_android_archive.py"

## Android 默认调试密钥库别名。
const DEFAULT_DEBUG_ALIAS: String = "androiddebugkey"

## Android 默认调试密钥库密码。
const DEFAULT_DEBUG_PASS: String = "android"

#endregion


#region Android 产物注入与熔断清理

## 将审计通过的 `.spck` 注入目标 `.apk` 或 `.aab` 并完成对齐重签，成功后删除外部临时 `.spck`。
func deploy(session: ShieldExportSession, abs_target: String, spck_abs: String) -> ShieldStepResult:
	var script_abs: String = session.resolve_project_root().path_join(REPACK_SCRIPT_REL)
	if not FileAccess.file_exists(script_abs):
		return ShieldStepResult.failure("Android repack script missing: " + script_abs)

	var py_bin: String = _resolve_python_binary()
	if py_bin.is_empty():
		return ShieldStepResult.failure("Python 3 interpreter not found for Android archive repacking")

	var sign_cfg: Dictionary = _resolve_signing_config(session)
	var pass_file: String = _write_temp_pass_file(abs_target, str(sign_cfg["pass"]))
	var args: PackedStringArray = _build_repack_args(script_abs, session, spck_abs, sign_cfg, pass_file)

	var out: Array = []
	var rc: int = OS.execute(py_bin, args, out, true)
	if not pass_file.is_empty() and FileAccess.file_exists(pass_file):
		DirAccess.remove_absolute(pass_file)

	var output_text: String = "\n".join(PackedStringArray(out)).strip_edges()
	if rc != 0:
		return ShieldStepResult.failure("Android archive repack failed: " + output_text, rc, output_text)

	if FileAccess.file_exists(spck_abs):
		DirAccess.remove_absolute(spck_abs)
	return ShieldStepResult.success(output_text)


## Fail-Closed 熔断时物理销毁未完成加密替换的 Android 归档及 v4 签名伴随文件。
func purge_android_artifacts(session: ShieldExportSession) -> void:
	var abs_target: String = session.resolve_abs_target()
	if not session.is_android_archive_target():
		return
	if FileAccess.file_exists(abs_target):
		DirAccess.remove_absolute(abs_target)
	var idsig_path: String = abs_target + ".idsig"
	if FileAccess.file_exists(idsig_path):
		DirAccess.remove_absolute(idsig_path)

#endregion


#region 工具链与签名配置解析

## 组装传给重打包脚本的命令行参数列表。
func _build_repack_args(
	script_abs: String,
	session: ShieldExportSession,
	spck_abs: String,
	sign_cfg: Dictionary,
	pass_file: String
) -> PackedStringArray:
	var args: PackedStringArray = PackedStringArray([
		script_abs,
		"--archive", session.resolve_abs_target(),
		"--spck", spck_abs,
	])
	if session.android_signed:
		args.append("--signed")

	_append_opt_arg(args, "--android-sdk", _read_editor_setting("export/android/android_sdk_path"))
	_append_opt_arg(args, "--java-sdk", _read_editor_setting("export/android/java_sdk_path"))
	_append_opt_arg(args, "--keystore", str(sign_cfg["path"]))
	_append_opt_arg(args, "--ks-alias", str(sign_cfg["alias"]))
	_append_opt_arg(args, "--ks-pass-file", pass_file)
	return args


## 按非空值向命令行参数数组追加键值选项。
func _append_opt_arg(args: PackedStringArray, flag: String, value: String) -> void:
	if not value.is_empty():
		args.append_array([flag, value])


## 按导出预设、环境变量、编辑器默认调试密钥库与用户主目录顺序解析签名密钥配置。
func _resolve_signing_config(session: ShieldExportSession) -> Dictionary:
	var cfg: Dictionary = {
		"path": session.android_keystore_path.strip_edges(),
		"alias": session.android_keystore_user.strip_edges(),
		"pass": session.android_keystore_password,
	}
	var env_prefix: String = "GODOT_ANDROID_KEYSTORE_DEBUG_" if session.is_debug else "GODOT_ANDROID_KEYSTORE_RELEASE_"
	_fill_signing_if_no_path(
		cfg,
		OS.get_environment(env_prefix + "PATH").strip_edges(),
		OS.get_environment(env_prefix + "USER").strip_edges(),
		OS.get_environment(env_prefix + "PASSWORD")
	)
	_fill_signing_if_no_path(
		cfg,
		_read_editor_setting("export/android/debug_keystore"),
		_read_editor_setting("export/android/debug_keystore_user"),
		_read_editor_setting("export/android/debug_keystore_pass")
	)
	_fill_signing_if_no_path(cfg, _find_home_debug_keystore(), DEFAULT_DEBUG_ALIAS, DEFAULT_DEBUG_PASS)
	if str(cfg["alias"]).is_empty():
		cfg["alias"] = DEFAULT_DEBUG_ALIAS
	if str(cfg["pass"]).is_empty():
		cfg["pass"] = DEFAULT_DEBUG_PASS
	return cfg


## 在密钥库路径尚未确定时，使用后备来源补齐缺失的路径、别名与密码字段。
func _fill_signing_if_no_path(cfg: Dictionary, path: String, alias: String, pass_val: String) -> void:
	if not str(cfg["path"]).is_empty():
		return
	cfg["path"] = path
	if str(cfg["alias"]).is_empty():
		cfg["alias"] = alias
	if str(cfg["pass"]).is_empty():
		cfg["pass"] = pass_val


## 将签名密码写入同目录一次性临时文件供子进程读取后即焚。
func _write_temp_pass_file(abs_target: String, ks_pass: String) -> String:
	if ks_pass.is_empty():
		return ""
	var pass_path: String = abs_target.get_base_dir().path_join(".shield_ks_pass_%d.tmp" % Time.get_ticks_usec())
	var fa: FileAccess = FileAccess.open(pass_path, FileAccess.WRITE)
	if fa == null:
		return ""
	fa.store_string(ks_pass)
	fa.close()
	return pass_path


## 探测宿主可用的 Python 3 解释器绝对路径，兼容 macOS GUI 进程精简 PATH 环境。
func _resolve_python_binary() -> String:
	var candidates: PackedStringArray = PackedStringArray([
		"/opt/homebrew/bin/python3",
		"/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
		"/usr/local/bin/python3",
		"/usr/bin/python3",
	])
	for path: String in candidates:
		if FileAccess.file_exists(path):
			return path
	var fallback: String = "python" if OS.get_name() == "Windows" else "python3"
	var probe_out: Array = []
	if OS.execute(fallback, PackedStringArray(["--version"]), probe_out, true) == 0:
		return fallback
	return ""


## 从当前 Godot 编辑器配置读取字符串项，在无头测试环境安全回退为空字符串。
func _read_editor_setting(key: String) -> String:
	if not Engine.is_editor_hint():
		return ""
	var settings: EditorSettings = EditorInterface.get_editor_settings()
	if settings == null or not settings.has_setting(key):
		return ""
	return str(settings.get_setting(key)).strip_edges()


## 查找当前用户主目录下的默认 Android 调试密钥库文件。
func _find_home_debug_keystore() -> String:
	var home: String = OS.get_environment("HOME").strip_edges()
	if home.is_empty():
		home = OS.get_environment("USERPROFILE").strip_edges()
	if home.is_empty():
		return ""
	var candidate: String = home.path_join(".android/debug.keystore")
	return candidate if FileAccess.file_exists(candidate) else ""

#endregion
