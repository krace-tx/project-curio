@tool
class_name ShieldArtifactDeployer
extends RefCounted

## 六端导出产物部署器。[br]
##
## [b]核心流程：[/b][br]
## 1. 按目标平台路由至 macOS `.app` 注入重签、Android `.apk/.aab` 剥离明文并无压缩注入、桌面单文件内嵌或外置 `.pck` 覆写；[br]
## 2. Fail-Closed 熔断时统一物理清理未加密 `.pck`、临时 `.spck`、`.app` 内部明文包及未加密 `.apk/.aab`。


#region 依赖注入

## 用于执行桌面单文件尾标内嵌的 CLI 客户端。
var _cli_client: ShieldCliClient = null

## 负责 Android APK 与 AAB 剥离明文、无压缩注入与重签名的协作者。
var _android_deployer: ShieldAndroidDeployer = null


## 初始化产物部署器，支持注入自定义 CLI 客户端与 Android 部署器。
func _init(cli_client: ShieldCliClient = null, android_deployer: ShieldAndroidDeployer = null) -> void:
	_cli_client = cli_client if cli_client != null else ShieldCliClient.new()
	_android_deployer = android_deployer if android_deployer != null else ShieldAndroidDeployer.new()

#endregion


#region 六端产物替换与内嵌

## 按目标形态将加密 .spck 注入 Android APK/AAB、macOS .app、桌面可执行尾标或覆写同目录 .pck。
func finalize(session: ShieldExportSession) -> ShieldStepResult:
	var abs_target: String = session.resolve_abs_target()
	var spck_out: String = session.resolve_spck_path()

	if session.is_android_archive_target():
		return _ensure_android_deployer().deploy(session, abs_target, spck_out)

	if session.is_macos_app_bundle():
		return _deploy_macos_bundle(session, abs_target, spck_out)

	# Windows/Linux 开启 embed_pck 时无外置 .pck，改为追加 .spck 与 16 字节动态尾标至可执行文件末尾
	if session.is_desktop_embed_target() and FileAccess.file_exists(abs_target):
		return _ensure_cli_client().run_embed(session, abs_target, spck_out)

	var sibling_pck: String = session.resolve_sibling_pck_path()
	if FileAccess.file_exists(sibling_pck):
		var rc_pck: Error = DirAccess.copy_absolute(spck_out, sibling_pck)
		if FileAccess.file_exists(spck_out):
			DirAccess.remove_absolute(spck_out)
		if rc_pck != OK:
			return ShieldStepResult.failure("failed to overwrite sibling pack: " + sibling_pck, int(rc_pck))
		return ShieldStepResult.success()

	return ShieldStepResult.success()


## 将加密底包注入 macOS .app 应用包内部资源目录并按需重签。
func _deploy_macos_bundle(session: ShieldExportSession, abs_target: String, spck_out: String) -> ShieldStepResult:
	var res_dir: String = abs_target.path_join("Contents/Resources")
	if not DirAccess.dir_exists_absolute(res_dir):
		return ShieldStepResult.failure("macOS bundle Resources directory missing: " + res_dir)
	var app_pck_path: String = session.resolve_app_pck_path()
	var rc_app: Error = DirAccess.copy_absolute(spck_out, app_pck_path)
	if FileAccess.file_exists(spck_out):
		DirAccess.remove_absolute(spck_out)
	if rc_app != OK:
		return ShieldStepResult.failure("failed to inject encrypted pack into macOS bundle", int(rc_app))
	return _reseal_macos_bundle_if_signed(abs_target, session.macos_codesign_identity)

#endregion


#region 未加密残留清理

## 物理删除临时 .spck、同目录明文 .pck、macOS .app 内部明文包及未加密 Android APK/AAB。
func purge_unencrypted_artifacts(session: ShieldExportSession) -> void:
	var spck_out: String = session.resolve_spck_path()
	if FileAccess.file_exists(spck_out):
		DirAccess.remove_absolute(spck_out)

	var sibling_pck: String = session.resolve_sibling_pck_path()
	if FileAccess.file_exists(sibling_pck):
		DirAccess.remove_absolute(sibling_pck)

	if session.is_macos_app_bundle():
		for app_pck in session.list_app_pck_paths():
			if FileAccess.file_exists(app_pck):
				DirAccess.remove_absolute(app_pck)

	_ensure_android_deployer().purge_android_artifacts(session)


## 惰性初始化 CLI 客户端，防止编辑器热重载 @tool 脚本后已有实例未重走 _init 触发空引用。
func _ensure_cli_client() -> ShieldCliClient:
	if _cli_client == null:
		_cli_client = ShieldCliClient.new()
	return _cli_client


## 惰性初始化 Android 部署器，防止编辑器热重载 @tool 脚本后新增字段保持空值。
func _ensure_android_deployer() -> ShieldAndroidDeployer:
	if _android_deployer == null:
		_android_deployer = ShieldAndroidDeployer.new()
	return _android_deployer


## 若 macOS .app 原先已携带代码签名，注入加密底包后重新执行 codesign 封签。
func _reseal_macos_bundle_if_signed(app_abs_path: String, identity: String) -> ShieldStepResult:
	if OS.get_name() != "macOS":
		return ShieldStepResult.success()
	if not DirAccess.dir_exists_absolute(app_abs_path.path_join("Contents/_CodeSignature")):
		return ShieldStepResult.success()

	var sign_id: String = identity.strip_edges()
	if sign_id.is_empty():
		sign_id = "-"
	var args: PackedStringArray = PackedStringArray([
		"--force",
		"--sign", sign_id,
		"--preserve-metadata=entitlements",
		app_abs_path,
	])
	var out: Array = []
	var rc: int = OS.execute("codesign", args, out, true)
	if rc != 0:
		return ShieldStepResult.failure("macOS bundle re-sign failed: " + "\n".join(PackedStringArray(out)).strip_edges(), rc)
	return ShieldStepResult.success()

#endregion
