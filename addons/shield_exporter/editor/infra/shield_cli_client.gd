@tool
class_name ShieldCliClient
extends RefCounted

## shield-cli 外部进程命令客户端，封装 doctor、build、audit 与 embed 子命令调用并统一返回 ShieldStepResult。


#region 依赖注入

## 本地工具链与二进制路径管理器。
var _toolchain: ShieldCliToolchain = null


## 初始化 CLI 客户端，支持传入自定义工具链管理器以便离线测试。
func _init(toolchain: ShieldCliToolchain = null) -> void:
	_toolchain = toolchain if toolchain != null else ShieldCliToolchain.new()

#endregion


#region 外部子命令封装

## 导出前执行工具链、模板指纹清单与导出预设五方配对体检。
func run_doctor(session: ShieldExportSession) -> ShieldStepResult:
	var root: String = session.resolve_project_root()
	var args: PackedStringArray = PackedStringArray([
		"doctor",
		"--project", root,
		"--key", root.path_join(session.key_rel),
		"--policy", root.path_join(session.policy_rel),
		"--strict-templates",
	])
	if not session.platform_tag.is_empty():
		args.append_array(["--platform", session.platform_tag])
	return _execute_cli(args, "Doctor check")


## 执行全套多态头文件刷新、四趟反 AI 变换、加密封包与符号映射归档。
func run_build(session: ShieldExportSession, out_spck_abs: String) -> ShieldStepResult:
	var compile_res: ShieldStepResult = _toolchain.ensure_cli_compiled()
	if not compile_res.ok:
		return compile_res

	var root: String = session.resolve_project_root()
	var key_abs: String = root.path_join(session.key_rel)
	var key_res: ShieldStepResult = _toolchain.require_key_exists(key_abs)
	if not key_res.ok:
		return key_res

	var args: PackedStringArray = PackedStringArray([
		"build",
		"--key", key_abs,
		"--in", root,
		"--out", out_spck_abs,
		"--gen-dir", root.path_join(ShieldCliToolchain.GEN_DIR_REL),
		"--ignore-file", root.path_join(".exportignore"),
		"--policy", root.path_join(session.policy_rel),
		"--lexicons", root.path_join(ShieldCliToolchain.LEXICON_DIR_REL),
		"--map-out", root.path_join(session.map_rel),
		"--seq", str(session.patch_seq),
	])
	return _execute_cli(args, "Shield build")


## 执行全工程全局混淆、自动分包切片并签发 base.spck、packs/*.spck 与 manifest.json/sig。
func run_slice(session: ShieldExportSession, out_dir_abs: String) -> ShieldStepResult:
	var compile_res: ShieldStepResult = _toolchain.ensure_cli_compiled()
	if not compile_res.ok:
		return compile_res

	var root: String = session.resolve_project_root()
	var key_abs: String = root.path_join(session.key_rel)
	var key_res: ShieldStepResult = _toolchain.require_key_exists(key_abs)
	if not key_res.ok:
		return key_res

	var release_seq: int = maxi(1, session.patch_seq)
	var args: PackedStringArray = PackedStringArray([
		"slice",
		"--key", key_abs,
		"--in", root,
		"--out-dir", out_dir_abs,
		"--gen-dir", root.path_join(ShieldCliToolchain.GEN_DIR_REL),
		"--ignore-file", root.path_join(".exportignore"),
		"--policy", root.path_join(session.policy_rel),
		"--lexicons", root.path_join(ShieldCliToolchain.LEXICON_DIR_REL),
		"--map-out", root.path_join(session.map_rel),
		"--release-seq", str(release_seq),
	])
	if not session.platform_tag.is_empty():
		args.append_array(["--platform", session.platform_tag])
	if not session.cdn_mirror.is_empty():
		args.append_array(["--cdn-mirror", session.cdn_mirror])
	if not session.only_modules.is_empty():
		args.append_array(["--only-modules", session.only_modules])
	if not session.slice_plan_rel.is_empty():
		var plan_abs: String = session.slice_plan_rel if session.slice_plan_rel.is_absolute_path() else root.path_join(session.slice_plan_rel)
		if FileAccess.file_exists(plan_abs):
			args.append_array(["--slice-plan", plan_abs])
	if not session.pin_map_rel.is_empty():
		var pin_abs: String = session.pin_map_rel if session.pin_map_rel.is_absolute_path() else root.path_join(session.pin_map_rel)
		if FileAccess.file_exists(pin_abs):
			args.append_array(["--pin-map", pin_abs])
	return _execute_cli(args, "Shield slice")


## 核验签名清单 Ed25519 签名及全部分包 SHA-256 与包头签名完整性。
func run_verify_manifest(session: ShieldExportSession, slice_dir_abs: String) -> ShieldStepResult:
	var root: String = session.resolve_project_root()
	var args: PackedStringArray = PackedStringArray([
		"verify-manifest",
		"--key", root.path_join(session.key_rel),
		"--in", slice_dir_abs.path_join("manifest.json"),
		"--sig", slice_dir_abs.path_join("manifest.sig"),
		"--packs-dir", slice_dir_abs.path_join("packs"),
	])
	return _execute_cli(args, "Manifest verify")


## 对刚生成的加密归档包执行零明文锚点、香农熵与全量密码学完整性审计。
func run_audit(session: ShieldExportSession, archive_abs_path: String) -> ShieldStepResult:
	var root: String = session.resolve_project_root()
	var args: PackedStringArray = PackedStringArray([
		"audit",
		"--key", root.path_join(session.key_rel),
		"--in", archive_abs_path,
	])
	return _execute_cli(args, "Archive audit")


## 将已签名加密归档与混淆定位尾标追加至桌面端单文件可执行程序尾部。
func run_embed(session: ShieldExportSession, exe_abs_path: String, spck_abs_path: String) -> ShieldStepResult:
	var root: String = session.resolve_project_root()
	var args: PackedStringArray = PackedStringArray([
		"embed",
		"--key", root.path_join(session.key_rel),
		"--exe", exe_abs_path,
		"--spck", spck_abs_path,
		"--out", exe_abs_path,
	])
	var res: ShieldStepResult = _execute_cli(args, "Binary embed")
	if res.ok and FileAccess.file_exists(spck_abs_path):
		DirAccess.remove_absolute(spck_abs_path)
	return res

#endregion


#region 进程调度底座

func _execute_cli(args: PackedStringArray, action_label: String) -> ShieldStepResult:
	var compile_res: ShieldStepResult = _toolchain.ensure_cli_compiled()
	if not compile_res.ok:
		return compile_res

	var bin_path: String = _toolchain.resolve_cli_binary_path()
	var out: Array = []
	var rc: int = OS.execute(bin_path, args, out, true)
	var output_text: String = "\n".join(PackedStringArray(out)).strip_edges()
	if rc != 0:
		return ShieldStepResult.failure(action_label + " failed: " + output_text, rc, output_text)
	return ShieldStepResult.success(output_text)

#endregion
