class_name PatchSystem
extends BasePatchSystem

## 分包热更新状态机总控实现。[br]
##
## [b]核心流程：[/b][br]
## 1. 协调启动检更、按需分包拉取、后台静默预下与卸载回收，通过 `_InflightTask` 合并并发请求；[br]
## 2. 委托 [PatchDiffPlanner]、[PatchStore] 与 [PatchMounter] 执行规划、原子提交与受控热挂载。

#region Module Dependency Manifest
## 框架运行时拓扑注册的模块唯一标识。
const MODULE_ID: StringName = &"patch"

## 强依赖模块列表，热更新底层传输统一收口于网络门面 BaseNetworkClient。
const REQUIRED_MODULES: Array[StringName] = [&"net"]

## 可选依赖模块列表，注入日志器用于记录状态跃迁。
const OPTIONAL_MODULES: Array[StringName] = [&"logger"]
#endregion


#region Constants & Inner Types
const _LOG_TAG: String = "Patch"

## 协程单飞等待句柄，用于在并发重入时广播首次异步任务结果。
class _InflightTask extends RefCounted:
	signal finished(result: Result)
	var done: bool = false
	var result: Result = null

	func complete(res: Result) -> void:
		if done:
			return
		done = true
		result = res
		finished.emit(res)
#endregion


#region Private State
var _net_client: BaseNetworkClient = null              ## 构造注入的网络门面，统一承载原始字节拉取与 Range 206 续传
var _logger: BaseFrameworkLogger = null                ## 构造注入的日志门面，为空时静默运行
var _config: PatchConfig = PatchConfig.new()           ## 当前生效的运行时热更新配置
var _state: PatchState.Value = PatchState.Value.IDLE   ## 当前状态机阶段
var _store: PatchStore = PatchStore.new()              ## 本地沙盒暂存区、A/B 清单与看门狗存储驱动
var _mounter: PatchMounter = PatchMounter.new()        ## 已挂载分包哈希与本进程已加载分包追踪器
var _verifier: PatchManifestVerifier = PatchManifestVerifier.new()  ## 远端清单拉取与签名防回滚校验器
var _planner: PatchDiffPlanner = PatchDiffPlanner.new()             ## 差异规划、依赖拓扑展开与空间预检器
var _downloader: PatchResumableDownloader = null                    ## 持有网络与存储依赖的批次下载调度器

var _active_manifest: PatchManifest = null             ## 当前本地生效清单，无补丁时回退首包基线
var _remote_manifest: PatchManifest = null             ## 最近一次验签通过的远端清单缓存
var _pending_plan: PatchPlan = null                    ## 最近一次启动检更产出的待执行计划

var _boot_check_flight: _InflightTask = null           ## 启动检更单飞槽
var _apply_flight: _InflightTask = null                ## 启动更新执行单飞槽
var _prefetch_flight: _InflightTask = null             ## 后台静默预下单飞槽
var _pack_flights: Dictionary = {}                     ## 按需分包就绪单飞表，键为 StringName
var _download_flights: Dictionary = {}                 ## 下载与晋升层单飞表，供后台预下与进场请求共享同一 HTTP 传输
var _default_pack_mounter_cb: Callable = Callable()        ## 启动期注册的默认分包挂载回调
var _default_manifest_verifier_cb: Callable = Callable()   ## 启动期注册的默认清单验签回调
var _default_pack_verifier_cb: Callable = Callable()       ## 启动期注册的默认分包验签回调
var _default_free_space_provider_cb: Callable = Callable() ## 启动期注册的默认磁盘余量查询回调
#endregion


#region Lifecycle
## 构造热更新系统实例，显式注入网络门面与可选日志门面。
func _init(net_client: BaseNetworkClient = null, logger: BaseFrameworkLogger = null) -> void:
	_net_client = net_client
	_logger = logger
	_downloader = PatchResumableDownloader.new(self, _net_client, _store)


## 执行框架模块初始化钩子。
func initialize() -> Result:
	return Result.ok()


## 释放系统资源并向全部飞行中的单飞等待者广播取消错误，防止协程永久挂起。
func dispose() -> void:
	var cancel_res: Result = Result.err_code(PatchState.ERR_CANCELLED, "PatchSystem disposed.")
	if _boot_check_flight != null:
		_boot_check_flight.complete(cancel_res)
		_boot_check_flight = null
	if _apply_flight != null:
		_apply_flight.complete(cancel_res)
		_apply_flight = null
	if _prefetch_flight != null:
		_prefetch_flight.complete(cancel_res)
		_prefetch_flight = null
	for key: Variant in _pack_flights.keys():
		var flight: _InflightTask = _pack_flights[key] as _InflightTask
		if flight != null:
			flight.complete(cancel_res)
	_pack_flights.clear()
	for key: Variant in _download_flights.keys():
		var dl_flight: _InflightTask = _download_flights[key] as _InflightTask
		if dl_flight != null:
			dl_flight.complete(cancel_res)
	_download_flights.clear()
	clear_default_hooks()
#endregion


#region Configuration & State Queries
## 注册启动期默认底层挂载、验签与磁盘空间钩子，并立即补全当前配置中未显式设置的回调。
func set_default_hooks(
	pack_mounter_cb: Callable = Callable(),
	manifest_verifier_cb: Callable = Callable(),
	pack_verifier_cb: Callable = Callable(),
	free_space_provider_cb: Callable = Callable()
) -> void:
	_default_pack_mounter_cb = pack_mounter_cb
	_default_manifest_verifier_cb = manifest_verifier_cb
	_default_pack_verifier_cb = pack_verifier_cb
	_default_free_space_provider_cb = free_space_provider_cb
	if _config != null:
		_apply_default_hooks(_config)


## 清除已注册的启动期默认回调钩子。
func clear_default_hooks() -> void:
	_default_pack_mounter_cb = Callable()
	_default_manifest_verifier_cb = Callable()
	_default_pack_verifier_cb = Callable()
	_default_free_space_provider_cb = Callable()


## 应用热更新配置并重置内存态缓存、挂载记录与沙盒路径。
func configure(config: PatchConfig) -> Result:
	if config == null:
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchConfig cannot be null.")
	var valid_res: Result = config.validate()
	if valid_res.is_err():
		return valid_res
	_config = config
	_apply_default_hooks(_config)
	_pending_plan = null
	_remote_manifest = null
	_mounter.reset()
	if not _config.build_id.is_empty():
		_store.configure(_config.patch_root_dir, _config.build_id)
		_active_manifest = _resolve_local_baseline()
	else:
		_active_manifest = null
	_transition_to(PatchState.Value.IDLE, {})
	return Result.ok()


func _apply_default_hooks(target: PatchConfig) -> void:
	if not target.pack_mounter_cb.is_valid() and _default_pack_mounter_cb.is_valid():
		target.pack_mounter_cb = _default_pack_mounter_cb
	if not target.manifest_verifier_cb.is_valid() and _default_manifest_verifier_cb.is_valid():
		target.manifest_verifier_cb = _default_manifest_verifier_cb
	if not target.pack_verifier_cb.is_valid() and _default_pack_verifier_cb.is_valid():
		target.pack_verifier_cb = _default_pack_verifier_cb
	if not target.free_space_provider_cb.is_valid() and _default_free_space_provider_cb.is_valid():
		target.free_space_provider_cb = _default_free_space_provider_cb


func get_state() -> PatchState.Value:
	return _state


func get_active_manifest() -> PatchManifest:
	return _active_manifest


func get_pending_plan() -> PatchPlan:
	return _pending_plan


func mark_pack_loaded(pack_id: StringName) -> void:
	_mounter.mark_pack_loaded(pack_id)


func is_pack_loaded(pack_id: StringName) -> bool:
	return _mounter.is_pack_loaded(pack_id)


## 冷启动阶段将本地已生效清单对应的已落盘分包按拓扑依赖顺序预挂载进 VFS。
func mount_active_packs_on_boot() -> Result:
	var mounted_now: PackedStringArray = PackedStringArray()
	var active: PatchManifest = _store.load_active_manifest()
	if active == null:
		return Result.ok({"mounted_packs": mounted_now, "release_seq": 0})
	_active_manifest = active
	var installed: Array[StringName] = _store.get_installed_packs()
	var target_ids: PackedStringArray = PackedStringArray()
	for entry: PatchPackEntry in active.packs:
		if entry.stage == PatchManifest.STAGE_BOOT:
			target_ids.append(entry.id)
		elif installed.has(StringName(entry.id)):
			target_ids.append(entry.id)
	var ordered: Array[PatchPackEntry] = []
	var topo_res: Result = _planner.expand_dependencies(target_ids, active, ordered)
	if topo_res.is_err():
		return topo_res
	for entry: PatchPackEntry in ordered:
		if not _store.has_valid_local_pack(entry, _config.pack_verifier_cb):
			continue
		var mount_res: Result = _mounter.mount_pack(_store.get_pack_path(entry.file), entry, _config)
		if mount_res.is_err():
			return mount_res
		mounted_now.append(entry.id)
	return Result.ok({"mounted_packs": mounted_now, "release_seq": active.release_seq})


## 递增冷启未确认计数；达到上限时自动回滚生效清单至上一健康基线并刷新内存引用。
func record_boot_attempt() -> Result:
	var res: Result = _store.record_boot_attempt(_config.max_unconfirmed_boots)
	if res.is_ok():
		_active_manifest = _resolve_local_baseline()
	return res


## 确认本次冷启动健康，清零看门狗计数、晋升健康基线并回收过期分包。
func confirm_boot_healthy() -> Result:
	var res: Result = _store.confirm_boot_healthy()
	if res.is_ok():
		_active_manifest = _resolve_local_baseline()
	return res


## 卸载已安装的按需分包并删除沙盒分包文件；若分包已在当前进程加载则拒绝卸载。
func uninstall_pack(pack_id: StringName) -> Result:
	if pack_id.is_empty():
		return Result.err_code(PatchState.ERR_DEP_MISSING, "Pack ID cannot be empty.")
	if _mounter.is_pack_loaded(pack_id):
		return Result.err_code(PatchState.ERR_BUSY, "Cannot uninstall loaded pack in active process: %s" % String(pack_id))
	var rm_rec: Result = _store.remove_installed_pack(pack_id)
	if rm_rec.is_err():
		return rm_rec
	var manifest: PatchManifest = _remote_manifest if _remote_manifest != null else _active_manifest
	var removed_file: String = ""
	if manifest != null:
		var entry: PatchPackEntry = manifest.get_pack(String(pack_id))
		if entry != null and entry.stage == PatchManifest.STAGE_ON_DEMAND:
			var del_res: Result = _store.delete_pack_files(entry.file)
			if del_res.is_err():
				return del_res
			removed_file = entry.file.get_file()
	return Result.ok({"pack_id": String(pack_id), "removed_file": removed_file})


func get_installed_packs() -> Array[StringName]:
	return _store.get_installed_packs()


func get_diagnostics() -> Dictionary:
	return {
		"state": PatchState.to_state_name(_state),
		"enabled": _config.enabled,
		"build_id": _config.build_id,
		"platform": _config.platform,
		"manifest_urls": _config.manifest_urls.duplicate(),
		"active_release_seq": _active_manifest.release_seq if _active_manifest != null else 0,
		"mounted_packs": _mounter.get_mounted_pack_ids(),
		"loaded_packs": _mounter.get_loaded_pack_ids(),
		"installed_packs": _store.get_installed_packs(),
		"guard": _store.load_guard_state(),
	}
#endregion


#region Public Async Orchestration
## 单飞入口：执行冷启动清单校验与启动期差异规划。
func check_boot_update_async(token: CancellationToken = null) -> Result:
	if _boot_check_flight != null:
		return await _await_flight_async(_boot_check_flight)
	var flight: _InflightTask = _InflightTask.new()
	_boot_check_flight = flight
	var res: Result = await _do_check_boot_update_async(token)
	_boot_check_flight = null
	flight.complete(res)
	return res


## 单飞入口：执行当前挂起的启动差异计划。
func apply_pending_update_async(token: CancellationToken = null) -> Result:
	if _apply_flight != null:
		return await _await_flight_async(_apply_flight)
	var flight: _InflightTask = _InflightTask.new()
	_apply_flight = flight
	var res: Result = await _do_apply_plan_async(_pending_plan, &"", token)
	_apply_flight = null
	flight.complete(res)
	return res


## 单飞入口：按需准备指定分包及其传递依赖并完成 VFS 热挂载。
func ensure_pack_ready_async(pack_id: StringName, token: CancellationToken = null) -> Result:
	if pack_id.is_empty():
		return Result.err_code(PatchState.ERR_DEP_MISSING, "Pack ID cannot be empty.")
	if _pack_flights.has(pack_id):
		return await _await_flight_async(_pack_flights[pack_id] as _InflightTask)
	var flight: _InflightTask = _InflightTask.new()
	_pack_flights[pack_id] = flight
	var res: Result = await _do_ensure_pack_ready_async(pack_id, token)
	_pack_flights.erase(pack_id)
	flight.complete(res)
	return res


## 单飞入口：在后台静默预下本地已装且过期的按需分包，仅落盘不提前挂载。
func prefetch_installed_packs_async(token: CancellationToken = null) -> Result:
	if _prefetch_flight != null:
		return await _await_flight_async(_prefetch_flight)
	var flight: _InflightTask = _InflightTask.new()
	_prefetch_flight = flight
	var res: Result = await _do_prefetch_installed_packs_async(token)
	_prefetch_flight = null
	flight.complete(res)
	return res
#endregion


#region Internal Flows
## 冷启动检更内部流程：拉取验签远端清单、处理离线降级并生成启动期差异计划。
func _do_check_boot_update_async(token: CancellationToken) -> Result:
	if not _config.enabled:
		var empty_plan: PatchPlan = PatchPlan.new()
		_pending_plan = empty_plan
		_transition_to(PatchState.Value.UP_TO_DATE, {"enabled": false})
		return Result.ok(empty_plan)

	var layout_res: Result = _store.ensure_layout()
	if layout_res.is_err():
		_transition_to(PatchState.Value.FAILED, {"error": layout_res.error_code()})
		return layout_res

	_transition_to(PatchState.Value.CHECKING_MANIFEST, {})
	var baseline: PatchManifest = _resolve_local_baseline()
	var guard: Dictionary = _store.load_guard_state()
	var local_hwm: int = maxi(int(guard.get("hwm_seq", 0)), baseline.release_seq if baseline != null else 0)

	var fetch_res: Result = await _verifier.fetch_and_verify_remote_async(
		_net_client, _config, local_hwm, token
	)
	if fetch_res.is_err():
		if _config.allow_offline_fallback and fetch_res.error_code() == PatchState.ERR_MANIFEST_FETCH:
			var fallback_plan: PatchPlan = PatchPlan.new()
			fallback_plan.local_release_seq = baseline.release_seq if baseline != null else 0
			_pending_plan = fallback_plan
			_transition_to(PatchState.Value.UP_TO_DATE, {"offline_fallback": true})
			return Result.ok(fallback_plan)
		_transition_to(PatchState.Value.FAILED, {"error": fetch_res.error_code()})
		return fetch_res

	_remote_manifest = fetch_res.value as PatchManifest
	var blacklisted: Array = guard.get("blacklisted_seqs", []) as Array
	var plan_res: Result = _planner.plan_boot(_remote_manifest, baseline, _store, _mounter, _config, blacklisted)
	if plan_res.is_err():
		_transition_to(PatchState.Value.FAILED, {"error": plan_res.error_code()})
		return plan_res

	var plan: PatchPlan = plan_res.value as PatchPlan
	_pending_plan = plan
	if plan.force_update_required:
		_transition_to(PatchState.Value.FORCE_UPDATE_REQUIRED, {"remote_build_id": _remote_manifest.build_id})
	elif not plan.has_changes():
		_transition_to(PatchState.Value.UP_TO_DATE, {"release_seq": plan.target_release_seq})
	else:
		_transition_to(
			PatchState.Value.PLAN_READY,
			{"download_count": plan.packs_to_download.size(), "restart_required": plan.restart_required}
		)
	return Result.ok(plan)


## 按需分包就绪内部流程：缺失远端清单时补拉，展开依赖后执行下载并热挂载进 VFS。
func _do_ensure_pack_ready_async(pack_id: StringName, token: CancellationToken) -> Result:
	if not _config.enabled:
		_mounter.mark_pack_loaded(pack_id)
		var noop_report: PatchApplyReport = PatchApplyReport.new()
		noop_report.outcome = PatchState.ApplyOutcome.NO_CHANGES
		noop_report.pack_id = pack_id
		return Result.ok(noop_report)

	var manifest: PatchManifest = _remote_manifest if _remote_manifest != null else _active_manifest
	if manifest == null:
		var check_res: Result = await check_boot_update_async(token)
		if check_res.is_err():
			return check_res
		manifest = _remote_manifest if _remote_manifest != null else _active_manifest
	if manifest == null:
		return Result.err_code(PatchState.ERR_MANIFEST_FETCH, "No manifest available to resolve pack.")

	var baseline: PatchManifest = _resolve_local_baseline()
	var plan_res: Result = _planner.plan_pack(pack_id, manifest, baseline, _store, _mounter, _config)
	if plan_res.is_err():
		return plan_res
	return await _do_apply_plan_async(plan_res.value as PatchPlan, pack_id, token)


## 执行差异计划的核心事务：先完成全部下载与晋升，再按重启分流或热挂载提交清单。
func _do_apply_plan_async(plan: PatchPlan, target_pack_id: StringName, token: CancellationToken) -> Result:
	var t0: int = Time.get_ticks_msec()
	var report: PatchApplyReport = PatchApplyReport.new()
	report.pack_id = target_pack_id

	if plan == null:
		report.outcome = PatchState.ApplyOutcome.NO_CHANGES
		return Result.ok(report)
	if plan.force_update_required:
		report.force_update_required = true
		report.outcome = PatchState.ApplyOutcome.FORCE_UPDATE_REQUIRED
		return Result.err_code(PatchState.ERR_FORCE_UPDATE, "Client build requires full package update.")
	if not plan.has_changes():
		if not target_pack_id.is_empty():
			_mounter.mark_pack_loaded(target_pack_id)
		report.release_seq = plan.target_release_seq
		report.outcome = PatchState.ApplyOutcome.NO_CHANGES
		report.elapsed_ms = maxi(0, Time.get_ticks_msec() - t0)
		_transition_to(PatchState.Value.DONE, report.to_dict())
		return Result.ok(report)

	if not plan.packs_to_download.is_empty():
		var dl_res: Result = await _download_and_promote_single_flight_async(plan, target_pack_id, report, token)
		if dl_res.is_err():
			_transition_to(PatchState.Value.FAILED, {"error": dl_res.error_code()})
			return dl_res

	if plan.restart_required:
		return _commit_restart_plan(plan, target_pack_id, report, t0)
	return _apply_hot_mount_plan(plan, target_pack_id, report, t0)


func _commit_restart_plan(plan: PatchPlan, target_pack_id: StringName, report: PatchApplyReport, t0: int) -> Result:
	_transition_to(PatchState.Value.COMMITTING_RESTART, {"release_seq": plan.target_release_seq})
	var commit_res: Result = _commit_manifest_if_present(plan)
	if commit_res.is_err():
		_transition_to(PatchState.Value.FAILED, {"error": commit_res.error_code()})
		return commit_res
	_record_installed_on_demand_packs(plan, target_pack_id)
	report.release_seq = plan.target_release_seq
	report.restart_required = true
	report.outcome = PatchState.ApplyOutcome.RESTART_REQUIRED
	report.elapsed_ms = maxi(0, Time.get_ticks_msec() - t0)
	_pending_plan = null
	_transition_to(PatchState.Value.RESTART_REQUIRED, report.to_dict())
	return Result.ok(report)


func _apply_hot_mount_plan(plan: PatchPlan, target_pack_id: StringName, report: PatchApplyReport, t0: int) -> Result:
	_transition_to(PatchState.Value.APPLYING_HOT_MOUNT, {"count": plan.packs_to_mount.size()})
	for entry: PatchPackEntry in plan.packs_to_mount:
		var pack_path: String = _store.get_pack_path(entry.file)
		var mount_res: Result = _mounter.mount_pack(pack_path, entry, _config)
		if mount_res.is_err():
			_transition_to(PatchState.Value.FAILED, {"error": mount_res.error_code()})
			return mount_res
		report.mounted_packs.append(entry.id)

	var hot_commit: Result = _commit_manifest_if_present(plan)
	if hot_commit.is_err():
		_transition_to(PatchState.Value.FAILED, {"error": hot_commit.error_code()})
		return hot_commit

	_record_installed_on_demand_packs(plan, target_pack_id)
	if not target_pack_id.is_empty():
		_mounter.mark_pack_loaded(target_pack_id)

	report.release_seq = plan.target_release_seq
	report.outcome = PatchState.ApplyOutcome.APPLIED_HOT
	report.elapsed_ms = maxi(0, Time.get_ticks_msec() - t0)
	_pending_plan = null
	_transition_to(PatchState.Value.DONE, report.to_dict())
	return Result.ok(report)


## 后台预下内部流程：串行检查已装按需分包并只落盘不挂载，单包失败跳过不阻塞其余分包。
func _do_prefetch_installed_packs_async(token: CancellationToken) -> Result:
	var prefetched: Array[StringName] = []
	var skipped: Array[StringName] = []
	var restart_needed: bool = false
	if not _config.enabled:
		return Result.ok({"prefetched_packs": prefetched, "skipped_packs": skipped, "restart_required": false})

	var manifest: PatchManifest = _remote_manifest if _remote_manifest != null else _active_manifest
	if manifest == null:
		return Result.ok({"prefetched_packs": prefetched, "skipped_packs": skipped, "restart_required": false})

	var installed: Array[StringName] = _store.get_installed_packs()
	var baseline: PatchManifest = _resolve_local_baseline()
	for pid: StringName in installed:
		if token != null and token.is_cancelled():
			return Result.err_code(PatchState.ERR_CANCELLED, "Background prefetch cancelled.")
		var plan_res: Result = _planner.plan_pack(pid, manifest, baseline, _store, _mounter, _config)
		if plan_res.is_err():
			skipped.append(pid)
			continue
		var plan: PatchPlan = plan_res.value as PatchPlan
		if plan.force_update_required or plan.packs_to_download.is_empty():
			skipped.append(pid)
			continue
		var temp_report: PatchApplyReport = PatchApplyReport.new()
		var dl_res: Result = await _download_and_promote_single_flight_async(plan, pid, temp_report, token)
		if dl_res.is_err():
			if dl_res.error_code() == PatchState.ERR_CANCELLED:
				return dl_res
			skipped.append(pid)
			continue
		prefetched.append(pid)
		if plan.restart_required:
			restart_needed = true

	return Result.ok({
		"prefetched_packs": prefetched,
		"skipped_packs": skipped,
		"restart_required": restart_needed,
	})
#endregion


#region Download Workers & Helpers
## 按 flight_key 合并并发下载与暂存晋升，使后台预下与业务主动请求共享同一 HTTP 传输。
func _download_and_promote_single_flight_async(
	plan: PatchPlan,
	flight_key: StringName,
	report: PatchApplyReport,
	token: CancellationToken
) -> Result:
	if not flight_key.is_empty() and _download_flights.has(flight_key):
		var shared_res: Result = await _await_flight_async(_download_flights[flight_key] as _InflightTask)
		if shared_res.is_ok() and shared_res.value is PackedStringArray:
			for pid: String in shared_res.value as PackedStringArray:
				if not report.downloaded_packs.has(pid):
					report.downloaded_packs.append(pid)
		return shared_res

	var flight: _InflightTask = null
	if not flight_key.is_empty():
		flight = _InflightTask.new()
		_download_flights[flight_key] = flight

	var dl_res: Result = await _download_all_packs_async(plan, report, token)
	var final_res: Result = dl_res
	if dl_res.is_ok():
		_transition_to(PatchState.Value.VERIFYING, {"count": plan.packs_to_download.size()})
		for entry: PatchPackEntry in plan.packs_to_download:
			var promo_res: Result = _store.promote_staged_pack(entry)
			if promo_res.is_err():
				final_res = promo_res
				break
		if final_res.is_ok():
			final_res = Result.ok(report.downloaded_packs)

	if flight != null:
		_download_flights.erase(flight_key)
		flight.complete(final_res)
	return final_res


## 持久化记录本次事务涉及的按需分包，供后续静默预下与冷启预挂检索。
func _record_installed_on_demand_packs(plan: PatchPlan, target_pack_id: StringName) -> void:
	if not target_pack_id.is_empty():
		_store.record_installed_pack(target_pack_id)
	for entry: PatchPackEntry in plan.packs_to_download:
		if entry.stage == PatchManifest.STAGE_ON_DEMAND:
			_store.record_installed_pack(StringName(entry.id))
	for entry: PatchPackEntry in plan.packs_to_mount:
		if entry.stage == PatchManifest.STAGE_ON_DEMAND:
			_store.record_installed_pack(StringName(entry.id))


## 委托下载调度器按并发上限拉取全部待更新分包，并转发聚合进度信号。
func _download_all_packs_async(plan: PatchPlan, report: PatchApplyReport, token: CancellationToken) -> Result:
	if plan.packs_to_download.is_empty():
		return Result.ok()
	_transition_to(PatchState.Value.DOWNLOADING, {"total_bytes": plan.total_download_bytes})
	var mirrors: PackedStringArray = _resolve_download_mirrors(plan.remote_manifest)
	var on_progress: Callable = func(done_bytes: int, total_bytes: int, pack_id: String) -> void:
		progress_updated.emit(done_bytes, total_bytes, pack_id)
	var batch_res: Result = await _downloader.download_batch_async(
		plan.packs_to_download, mirrors, _config, on_progress, token
	)
	if batch_res.is_err():
		return batch_res
	if batch_res.value is PackedStringArray:
		for pid: String in batch_res.value as PackedStringArray:
			report.downloaded_packs.append(pid)
	return Result.ok()


func _resolve_download_mirrors(remote: PatchManifest) -> PackedStringArray:
	if remote != null and not remote.cdn_mirrors.is_empty():
		return remote.cdn_mirrors
	return _config.manifest_urls


func _commit_manifest_if_present(plan: PatchPlan) -> Result:
	if plan.remote_manifest == null:
		return Result.ok()
	var commit_res: Result = _store.commit_active_manifest(plan.remote_manifest)
	if commit_res.is_ok():
		_active_manifest = plan.remote_manifest
	return commit_res


func _resolve_local_baseline() -> PatchManifest:
	var active: PatchManifest = _store.load_active_manifest()
	if active != null:
		return active
	return _store.load_base_manifest(_config)


func _transition_to(next_state: PatchState.Value, detail: Dictionary) -> void:
	_state = next_state
	if _logger != null:
		_logger.info(_LOG_TAG, "State -> %s" % PatchState.to_state_name(next_state))
	state_changed.emit(next_state, detail)


func _await_flight_async(flight: _InflightTask) -> Result:
	if flight.done:
		return flight.result
	var res: Variant = await flight.finished
	return res as Result
#endregion
