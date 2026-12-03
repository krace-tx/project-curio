@tool
class_name ShieldExportPipeline
extends RefCounted

## Shield 导出两阶段 Fail-Closed 状态机编排器。[br]
##
## [b]核心流程：[/b][br]
## 1. 在 `_export_begin` 执行定制发布模板检查与五方指纹前检，结果锁存至会话对象；[br]
## 2. 在 `_export_end` 串联加密封包或分包切片、安全审计与六端产物部署，任一失败立即触发清盘熔断。


#region 依赖组装

## 外部多态编译器命令行客户端。
var _cli_client: ShieldCliClient = null

## 六端产物替换与未加密残留清理器。
var _deployer: ShieldArtifactDeployer = null


## 初始化流程编排器，默认装配共享 CLI 客户端与产物部署器。
func _init(cli_client: ShieldCliClient = null, deployer: ShieldArtifactDeployer = null) -> void:
	_cli_client = cli_client if cli_client != null else ShieldCliClient.new()
	_deployer = deployer if deployer != null else ShieldArtifactDeployer.new(_cli_client)

#endregion


#region 导出两阶段编排

## 在 _export_begin 阶段执行定制模板与五方指纹前检；因引擎不支持在此中断导出，仅将结果锁存至 session.preflight_ok 供 _export_end 熔断判定。
func run_preflight(session: ShieldExportSession) -> bool:
	session.preflight_ok = false
	if not session.is_active():
		return false

	if session.custom_template_release.strip_edges().is_empty():
		push_error("[Shield] Preflight aborted: custom_template/release is empty.")
		return false

	var doc_res: ShieldStepResult = _cli_client.run_doctor(session)
	if not doc_res.ok:
		push_error("[Shield] " + doc_res.error_message)
		return false

	if not doc_res.stdout_text.is_empty():
		print("[Shield] " + doc_res.stdout_text)
	session.preflight_ok = true
	return true


## 执行导出收尾四道串行关卡：前检复核、加密封包、安全审计与平台产物落盘，任一失败立即触发清盘熔断。
func run_finalize(session: ShieldExportSession) -> bool:
	if not session.is_active():
		return true

	# 前检未通过时 Godot 已写出明文 .pck，立即熔断清盘防止未加密包流出
	if not session.preflight_ok:
		_abort(session, "preflight consistency check failed")
		return false

	var spck_out: String = session.resolve_spck_path()
	if not _check_step(session, _stage_encrypted_pack(session, spck_out)):
		return false
	if not _check_step(session, _cli_client.run_audit(session, spck_out)):
		return false
	if not _check_step(session, _deployer.finalize(session)):
		return false

	session.preflight_ok = false
	return true


## 按分包切片开关产出待审计的加密底包 .spck 并落盘至目标临时路径。
func _stage_encrypted_pack(session: ShieldExportSession, spck_out: String) -> ShieldStepResult:
	if not session.enable_pack_slicing:
		var build_res: ShieldStepResult = _cli_client.run_build(session, spck_out)
		if build_res.ok and not build_res.stdout_text.is_empty():
			print("[Shield] " + build_res.stdout_text + " -> " + spck_out)
		return ShieldStepResult.success() if build_res.ok else build_res

	var slice_dir: String = session.resolve_slice_dir()
	var slice_res: ShieldStepResult = _cli_client.run_slice(session, slice_dir)
	if not slice_res.ok:
		return slice_res
	print("[Shield] " + slice_res.stdout_text)

	var verify_res: ShieldStepResult = _cli_client.run_verify_manifest(session, slice_dir)
	if not verify_res.ok:
		return verify_res
	print("[Shield] " + verify_res.stdout_text)

	var base_spck: String = slice_dir.path_join("base.spck")
	if not FileAccess.file_exists(base_spck) or DirAccess.copy_absolute(base_spck, spck_out) != OK:
		return ShieldStepResult.failure("failed to stage sliced base.spck for platform deployment")
	return ShieldStepResult.success()


## 核验单步执行结果，成功打印摘要日志，失败立即触发 Fail-Closed 熔断清盘。
func _check_step(session: ShieldExportSession, res: ShieldStepResult) -> bool:
	if res == null or not res.ok:
		_abort(session, res.error_message if res != null else "pipeline step returned null result")
		return false
	if not res.stdout_text.is_empty():
		print("[Shield] " + res.stdout_text)
	return true

#endregion


#region Fail-Closed 熔断处理

## 复位前检标志、物理销毁全部未加密导出残留并输出阻断错误。
func _abort(session: ShieldExportSession, reason: String) -> void:
	session.preflight_ok = false
	_deployer.purge_unencrypted_artifacts(session)
	push_error("[Shield] Export aborted: " + reason + ". Unencrypted packs purged.")

#endregion
