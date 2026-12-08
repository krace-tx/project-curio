class_name PatchDiffPlanner
extends RefCounted

## 启动期与按需模块差异规划器。[br]
##
## [b]核心流程：[/b][br]
## 1. 对远端清单与本地基线执行 DFS 依赖拓扑展开与环路检测，筛出待下载分包集合；[br]
## 2. 按重启策略、崩溃黑名单与磁盘空间预检输出强类型 [PatchPlan]，零磁盘写入与网络 I/O。

#region Constants
const _VISIT_NONE: int = 0        ## DFS 拓扑未访问标记
const _VISIT_IN_PROGRESS: int = 1 ## DFS 当前递归栈中标记，用于环检测
const _VISIT_DONE: int = 2        ## DFS 已完成展开标记
#endregion


#region Public Planning APIs
## 规划冷启动阶段必更分包差异集，自动处理整包强更与崩溃黑名单熔断跳过。
func plan_boot(
	remote: PatchManifest,
	local_baseline: PatchManifest,
	store: PatchStore,
	mounter: PatchMounter,
	config: PatchConfig,
	blacklisted_seqs: Array
) -> Result:
	var plan: PatchPlan = PatchPlan.new()
	plan.remote_manifest = remote
	plan.local_release_seq = local_baseline.release_seq if local_baseline != null else 0
	plan.target_release_seq = remote.release_seq

	if _is_force_update(remote, config):
		plan.force_update_required = true
		return Result.ok(plan)

	if _is_seq_blacklisted(blacklisted_seqs, remote.release_seq):
		plan.skipped_blacklisted_seq = remote.release_seq
		return Result.ok(plan)

	var boot_ids: PackedStringArray = PackedStringArray()
	for entry: PatchPackEntry in remote.packs:
		if entry.stage == PatchManifest.STAGE_BOOT:
			boot_ids.append(entry.id)

	return _build_plan_for_targets(boot_ids, remote, local_baseline, store, mounter, config, plan)


## 规划单个按需分包及其传递依赖分包的下载与挂载计划。
func plan_pack(
	pack_id: StringName,
	remote: PatchManifest,
	local_baseline: PatchManifest,
	store: PatchStore,
	mounter: PatchMounter,
	config: PatchConfig
) -> Result:
	var plan: PatchPlan = PatchPlan.new()
	plan.remote_manifest = remote
	plan.local_release_seq = local_baseline.release_seq if local_baseline != null else 0
	plan.target_release_seq = remote.release_seq

	if _is_force_update(remote, config):
		plan.force_update_required = true
		return Result.ok(plan)

	var target_pack_id: String = _resolve_pack_id(pack_id, remote)
	if target_pack_id.is_empty():
		return Result.err_code(PatchState.ERR_DEP_MISSING, "Pack not found in manifest: %s" % String(pack_id))

	var targets: PackedStringArray = PackedStringArray([target_pack_id])
	return _build_plan_for_targets(targets, remote, local_baseline, store, mounter, config, plan)
#endregion


#region Dependency Expansion & Policy Checks
## 展开目标集合的前置依赖拓扑，区分待下载、待热挂与需重启项，并执行磁盘剩余空间预检。
func _build_plan_for_targets(
	target_ids: PackedStringArray,
	remote: PatchManifest,
	local_baseline: PatchManifest,
	store: PatchStore,
	mounter: PatchMounter,
	config: PatchConfig,
	plan: PatchPlan
) -> Result:
	var ordered: Array[PatchPackEntry] = []
	var topo_res: Result = _expand_dependencies_topo(target_ids, remote, ordered)
	if topo_res.is_err():
		return topo_res

	for entry: PatchPackEntry in ordered:
		var local_entry: PatchPackEntry = local_baseline.get_pack(entry.id) if local_baseline != null else null
		var hash_matches_baseline: bool = local_entry != null and local_entry.sha256 == entry.sha256
		var has_valid_disk_pack: bool = store.has_valid_local_pack(entry, config.pack_verifier_cb)
		var already_mounted: bool = mounter.is_pack_mounted_with_hash(entry.id, entry.sha256)

		# 基线哈希一致时，boot 分包直接复用；on_demand 分包若磁盘已有合法文件则仅需补挂
		if hash_matches_baseline and (entry.stage == PatchManifest.STAGE_BOOT or already_mounted or has_valid_disk_pack):
			if entry.stage == PatchManifest.STAGE_ON_DEMAND and not already_mounted and has_valid_disk_pack:
				plan.packs_to_mount.append(entry)
			continue

		if not has_valid_disk_pack:
			plan.packs_to_download.append(entry)
			plan.total_download_bytes += entry.size

		var loaded_in_mem: bool = mounter.is_pack_loaded(StringName(entry.id))
		if entry.restart_required or loaded_in_mem:
			plan.restart_required = true
		elif not already_mounted:
			plan.packs_to_mount.append(entry)

	if plan.total_download_bytes > 0 and config.free_space_provider_cb.is_valid():
		var free_bytes: int = int(config.free_space_provider_cb.call(store.get_root_dir()))
		var required_bytes: int = plan.total_download_bytes + config.min_free_space_margin_bytes
		if free_bytes >= 0 and free_bytes < required_bytes:
			return Result.err_code(
				PatchState.ERR_DISK_SPACE,
				"Insufficient disk space: need %d bytes, available %d bytes." % [required_bytes, free_bytes]
			)

	return Result.ok(plan)


## 按三色 DFS 对目标分包执行后序拓扑排序，保证被依赖分包排在依赖方之前。
func expand_dependencies(
	target_ids: PackedStringArray,
	remote: PatchManifest,
	out_ordered: Array[PatchPackEntry]
) -> Result:
	return _expand_dependencies_topo(target_ids, remote, out_ordered)


## 按三色 DFS 对目标分包执行后序拓扑排序，保证被依赖分包排在依赖方之前。
func _expand_dependencies_topo(
	target_ids: PackedStringArray,
	remote: PatchManifest,
	out_ordered: Array[PatchPackEntry]
) -> Result:
	var visit_state: Dictionary = {}
	for pack_id: String in target_ids:
		var dfs_res: Result = _dfs_visit(pack_id, remote, visit_state, out_ordered)
		if dfs_res.is_err():
			return dfs_res
	return Result.ok()


func _dfs_visit(
	pack_id: String,
	remote: PatchManifest,
	visit_state: Dictionary,
	out_ordered: Array[PatchPackEntry]
) -> Result:
	var state: int = int(visit_state.get(pack_id, _VISIT_NONE))
	if state == _VISIT_DONE:
		return Result.ok()
	if state == _VISIT_IN_PROGRESS:
		return Result.err_code(PatchState.ERR_DEP_CYCLE, "Circular pack dependency detected at: %s" % pack_id)

	var entry: PatchPackEntry = remote.get_pack(pack_id)
	if entry == null:
		return Result.err_code(PatchState.ERR_DEP_MISSING, "Missing pack dependency in manifest: %s" % pack_id)

	visit_state[pack_id] = _VISIT_IN_PROGRESS
	for dep_id: String in entry.deps:
		var dep_res: Result = _dfs_visit(dep_id, remote, visit_state, out_ordered)
		if dep_res.is_err():
			return dep_res
	visit_state[pack_id] = _VISIT_DONE
	out_ordered.append(entry)
	return Result.ok()


## 按整数比对序列号是否在崩溃熔断黑名单内，避免 JSON 浮点数与整数类型不匹配。
func _is_seq_blacklisted(blacklisted_seqs: Array, release_seq: int) -> bool:
	for item: Variant in blacklisted_seqs:
		if int(item) == release_seq:
			return true
	return false


func _is_force_update(remote: PatchManifest, config: PatchConfig) -> bool:
	if not remote.min_force_update_build.is_empty() and remote.min_force_update_build != config.build_id:
		return true
	return remote.build_id != config.build_id


## 优先匹配与 pack_id 同名的分包标识，未命中时回退匹配 mod_ 前缀分包。
func _resolve_pack_id(pack_id: StringName, remote: PatchManifest) -> String:
	var raw: String = String(pack_id).strip_edges()
	if raw.is_empty():
		return ""
	if remote.has_pack(raw):
		return raw
	var prefixed: String = "mod_%s" % raw
	if remote.has_pack(prefixed):
		return prefixed
	return ""
#endregion
