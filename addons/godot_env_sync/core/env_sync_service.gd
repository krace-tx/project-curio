@tool
class_name EnvSyncService
extends RefCounted

## 环境同步无头应用门面，统一编排契约解析、巡检、配置同步与后台安装任务


class StartOutcome extends RefCounted:
	var started: bool = false
	var task_title: String = ""
	var immediate_logs: PackedStringArray = PackedStringArray()
	var skip_message: String = ""
	var error_message: String = ""


class PollOutcome extends RefCounted:
	var lines: PackedStringArray = PackedStringArray()
	var post_logs: PackedStringArray = PackedStringArray()
	var finished: bool = false
	var exit_code: int = 0
	var task_title: String = ""


var _runner: EnvShellRunner = EnvShellRunner.new()
var _last_report: EnvSyncReport = null
var _active_item_id: StringName = &""
var _active_task_title: String = ""


func is_busy() -> bool:
	return _runner.is_running()


func active_item_id() -> StringName:
	return _active_item_id


func active_task_title() -> String:
	return _active_task_title


func last_report() -> EnvSyncReport:
	return _last_report


func inspect(user_paths: EnvSyncPaths = null, allow_remote: bool = false) -> EnvSyncReport:
	var lock_data: Dictionary = EnvLockStore.load_lock()
	var explicit_root: String = user_paths.toolchain_root if user_paths != null else ""
	var initial_src: String = user_paths.godot_src_path if user_paths != null else str(lock_data.get("godot_src_path", ""))
	var contract: EnvSyncContract = EnvContractResolver.resolve_current_contract(initial_src, allow_remote)
	var defaults: EnvSyncPaths = EnvSettingsGateway.detect_default_paths(contract, lock_data, explicit_root)
	var effective_paths: EnvSyncPaths = user_paths.fill_missing_from(defaults) if user_paths != null else defaults
	if effective_paths.godot_src_path != initial_src and contract.source == "fallback":
		contract = EnvContractResolver.resolve_current_contract(effective_paths.godot_src_path, allow_remote)

	var drift: EnvSyncReport.DriftState = EnvLockStore.check_drift(contract, lock_data)
	var items: Array[EnvSyncReport.ComponentItem] = EnvProbeService.probe_items(contract, effective_paths)
	var missing_count: int = 0
	for item: EnvSyncReport.ComponentItem in items:
		if item.needs_attention():
			missing_count += 1

	var report := EnvSyncReport.new()
	report.contract = contract
	report.paths = effective_paths
	report.drift = drift
	report.items = items
	report.missing_count = missing_count
	report.all_required_ready = missing_count == 0
	_last_report = report
	return report


func save_settings(paths: EnvSyncPaths) -> PackedStringArray:
	var contract: EnvSyncContract = _ensure_contract(paths)
	return EnvSettingsGateway.sync_settings_and_lock(contract, paths)


func start_item_action(item: EnvSyncReport.ComponentItem, paths: EnvSyncPaths) -> StartOutcome:
	var out := StartOutcome.new()
	if item == null or is_busy():
		return out
	if item.action == EnvSyncReport.Action.ENABLE_ASTC:
		out.immediate_logs = save_settings(paths)
		return out
	var contract: EnvSyncContract = _ensure_contract(paths)
	var cmd: String = EnvCommandBuilder.build_for_item(item, contract, paths)
	if cmd.is_empty():
		out.skip_message = "[Skip] No installer action configured for " + item.title
		return out
	return _start_shell(item.title, cmd, item.id, out)


func start_shield_keygen(key_path: String, paths: EnvSyncPaths) -> StartOutcome:
	var out := StartOutcome.new()
	if is_busy():
		return out
	out.immediate_logs = save_settings(paths)
	var cmd: String = EnvShieldKeyService.build_generate_cmd(key_path)
	return _start_shell("Generate Shield Key", cmd, &"shield_master_key", out)


func start_align_all(paths: EnvSyncPaths) -> StartOutcome:
	var out := StartOutcome.new()
	if is_busy():
		return out
	out.immediate_logs = save_settings(paths)
	var report: EnvSyncReport = inspect(paths, false)
	var batch_cmd: String = EnvCommandBuilder.build_align_all(report)
	if batch_cmd.is_empty():
		out.skip_message = "[Done] All required components match the current engine version"
		return out
	return _start_shell("Align All", batch_cmd, &"__align_all__", out)


func stop_task() -> void:
	_runner.stop()


func poll_task(paths: EnvSyncPaths) -> PollOutcome:
	var update: EnvShellRunner.Update = _runner.poll_updates()
	var out := PollOutcome.new()
	out.lines = update.lines
	out.finished = update.finished
	out.exit_code = update.exit_code
	if update.finished:
		out.task_title = _active_task_title
		_active_item_id = &""
		_active_task_title = ""
		if update.exit_code == 0:
			out.post_logs = save_settings(paths)
	return out


func shutdown() -> void:
	_runner.shutdown()


func _ensure_contract(paths: EnvSyncPaths) -> EnvSyncContract:
	if _last_report != null and _last_report.contract != null:
		return _last_report.contract
	return EnvContractResolver.resolve_current_contract(paths.godot_src_path if paths != null else "", false)


func _start_shell(title: String, shell_cmd: String, item_id: StringName, out: StartOutcome) -> StartOutcome:
	if _runner.start(shell_cmd):
		_active_item_id = item_id
		_active_task_title = title
		out.started = true
		out.task_title = title
	else:
		out.error_message = "✖ Could not start background process"
	return out
