class_name PatchStore
extends RefCounted

## 本地热更补丁沙盒存储管理器。[br]
##
## [b]核心流程：[/b][br]
## 1. 按 `build_id` 隔离本地暂存区与不可变分包目录，管理 `.part` 断点续传与落盘校验；[br]
## 2. 通过双份清单切换维护 A/B 健康基线、看门狗崩溃计数、黑名单高水位与过期分包回收。

#region Constants & State
const _DIR_STAGING: String = "staging"                     ## 下载中 .part 残片暂存子目录
const _DIR_PACKS: String = "packs"                         ## 已验签落盘的不可变分包目录
const _FILE_ACTIVE_MANIFEST: String = "active_manifest.json"       ## 当前生效清单文件名
const _FILE_ACTIVE_SIG: String = "active_manifest.sig"             ## 当前生效清单签名文件名
const _FILE_LAST_GOOD_MANIFEST: String = "last_good_manifest.json" ## 上一健康清单备份文件名
const _FILE_LAST_GOOD_SIG: String = "last_good_manifest.sig"       ## 上一健康清单签名备份文件名
const _FILE_BOOT_GUARD: String = "boot_guard.json"                 ## 看门狗计数、黑名单、高水位与已装模块状态文件

var _root_dir: String = "" ## 当前 build_id 隔离后的本地补丁沙盒根路径
#endregion


#region Path & Directory Layout
## 绑定沙盒根目录与构建指纹，隔离不同引擎构建号的热更产物。
func configure(patch_root_dir: String, build_id: String) -> void:
	_root_dir = patch_root_dir.path_join(build_id)


func get_root_dir() -> String:
	return _root_dir


func get_staging_dir() -> String:
	return _root_dir.path_join(_DIR_STAGING)


func get_packs_dir() -> String:
	return _root_dir.path_join(_DIR_PACKS)


func get_staging_part_path(file_name: String) -> String:
	return get_staging_dir().path_join("%s.part" % file_name.get_file())


func get_pack_path(file_name: String) -> String:
	return get_packs_dir().path_join(file_name.get_file())


## 幂等创建根目录、暂存区与生效分包目录。
func ensure_layout() -> Result:
	if _root_dir.is_empty():
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchStore root directory is empty.")
	for dir_path: String in [_root_dir, get_staging_dir(), get_packs_dir()]:
		var res: Result = SandboxFS.ensure_dir_exists(dir_path)
		if res.is_err():
			return Result.err_code(PatchState.ERR_STORE_IO, "Failed to create patch directory: %s" % dir_path)
	return Result.ok()
#endregion


#region Manifest & Pack Operations
## 读取本地当前生效清单与配套签名，不存在或损坏时返回空。
func load_active_manifest() -> PatchManifest:
	return _load_manifest_pair(_FILE_ACTIVE_MANIFEST, _FILE_ACTIVE_SIG)


## 读取上一已确认健康清单与配套签名，供回滚与 GC 保留使用。
func load_last_good_manifest() -> PatchManifest:
	return _load_manifest_pair(_FILE_LAST_GOOD_MANIFEST, _FILE_LAST_GOOD_SIG)


## 读取首包内置基线清单；优先使用配置中的内存覆写文本，其次探测配置路径与内置基线路径。
func load_base_manifest(config: PatchConfig) -> PatchManifest:
	if config == null:
		return null
	if not config.base_manifest_json_override.is_empty():
		var override_res: Result = PatchManifest.from_bytes(config.base_manifest_json_override.to_utf8_buffer())
		return override_res.value as PatchManifest if override_res.is_ok() else null
	for candidate: String in [config.base_manifest_path, "res://.shield/baseline_manifest.json"]:
		if candidate.is_empty() or not FileIO.file_exists(candidate):
			continue
		var read_res: Result = FileIO.read_bytes(candidate)
		if read_res.is_err():
			continue
		var parse_res: Result = PatchManifest.from_bytes(read_res.value as PackedByteArray)
		if parse_res.is_ok():
			return parse_res.value as PatchManifest
	return null


## 核验本地 packs 目录下分包是否存在且字节大小、SHA-256 与可选签名全部合法。
func has_valid_local_pack(entry: PatchPackEntry, pack_verifier_cb: Callable = Callable()) -> bool:
	var pack_path: String = get_pack_path(entry.file)
	if not FileIO.file_exists(pack_path):
		return false
	if entry.size > 0 and FileIO.get_file_size(pack_path) != entry.size:
		return false
	var hash_res: Result = FileIO.sha256(pack_path)
	if hash_res.is_err() or str(hash_res.value).to_lower() != entry.sha256:
		return false
	if pack_verifier_cb.is_valid() and not bool(pack_verifier_cb.call(pack_path, entry)):
		return false
	return true


## 将已验签通过的暂存 .part 文件原子重命名移入 packs 目录。
func promote_staged_pack(entry: PatchPackEntry) -> Result:
	var part_path: String = get_staging_part_path(entry.file)
	var final_path: String = get_pack_path(entry.file)
	if not FileIO.file_exists(part_path):
		return Result.err_code(PatchState.ERR_STORE_IO, "Missing staged part file: %s" % part_path)
	var rename_res: Result = FileIO.rename_file(part_path, final_path)
	if rename_res.is_err():
		return Result.err_code(PatchState.ERR_STORE_IO, "Failed to promote staged pack: %s" % entry.file)
	return Result.ok(final_path)


## 按先写签名、再原子写清单、最后更新高水位的顺序提交新生效清单，防断电撕裂。
func commit_active_manifest(manifest: PatchManifest) -> Result:
	var layout_res: Result = ensure_layout()
	if layout_res.is_err():
		return layout_res
	var payload_bytes: PackedByteArray = manifest.raw_bytes
	if payload_bytes.is_empty():
		payload_bytes = JSON.stringify(manifest.to_dict()).to_utf8_buffer()
	var sig_path: String = _root_dir.path_join(_FILE_ACTIVE_SIG)
	var sig_res: Result = FileIO.write_bytes(sig_path, manifest.signature_bytes, true)
	if sig_res.is_err():
		return Result.err_code(PatchState.ERR_STORE_IO, "Failed to write active manifest signature.")
	var json_path: String = _root_dir.path_join(_FILE_ACTIVE_MANIFEST)
	var json_res: Result = FileIO.write_bytes(json_path, payload_bytes, true)
	if json_res.is_err():
		return Result.err_code(PatchState.ERR_STORE_IO, "Failed to write active manifest.")
	var guard: Dictionary = load_guard_state()
	if manifest.release_seq > int(guard.get("hwm_seq", 0)):
		guard["hwm_seq"] = manifest.release_seq
	return save_guard_state(guard)
#endregion


#region Guard State, Installed Packs & Watchdog
## 读取并归一化看门狗状态，强制将 JSON 数值数组转为整数数组以避免类型比较失配。
func load_guard_state() -> Dictionary:
	var path: String = _root_dir.path_join(_FILE_BOOT_GUARD)
	if _root_dir.is_empty() or not FileIO.file_exists(path):
		return {"unconfirmed_boots": 0, "blacklisted_seqs": [], "hwm_seq": 0, "installed_packs": []}
	var read_res: Result = FileIO.read_json(path)
	if read_res.is_err() or not (read_res.value is Dictionary):
		return {"unconfirmed_boots": 0, "blacklisted_seqs": [], "hwm_seq": 0, "installed_packs": []}
	var data: Dictionary = read_res.value as Dictionary
	var normalized_blacklisted: Array[int] = []
	var raw_bl: Variant = data.get("blacklisted_seqs", [])
	if raw_bl is Array:
		for item: Variant in raw_bl as Array:
			var seq_val: int = int(item)
			if not normalized_blacklisted.has(seq_val):
				normalized_blacklisted.append(seq_val)
	var normalized_installed: Array[String] = []
	var raw_inst: Variant = data.get("installed_packs", data.get("installed_modules", []))
	if raw_inst is Array:
		for item: Variant in raw_inst as Array:
			var pack_str: String = str(item).strip_edges()
			if not pack_str.is_empty() and not normalized_installed.has(pack_str):
				normalized_installed.append(pack_str)
	data["blacklisted_seqs"] = normalized_blacklisted
	data["installed_packs"] = normalized_installed
	data.erase("installed_modules")
	data["unconfirmed_boots"] = int(data.get("unconfirmed_boots", 0))
	data["hwm_seq"] = int(data.get("hwm_seq", 0))
	return data


## 持久化登记一个已下载安装过的按需分包标识，供后台静默预下与冷启预挂使用。
func record_installed_pack(pack_id: StringName) -> Result:
	var pack_str: String = String(pack_id).strip_edges()
	if pack_str.is_empty():
		return Result.ok()
	var guard: Dictionary = load_guard_state()
	var installed: Array = guard.get("installed_packs", []) as Array
	if installed.has(pack_str):
		return Result.ok()
	installed.append(pack_str)
	guard["installed_packs"] = installed
	return save_guard_state(guard)


## 从已安装按需分包列表中移除指定分包标识。
func remove_installed_pack(pack_id: StringName) -> Result:
	var pack_str: String = String(pack_id).strip_edges()
	if pack_str.is_empty():
		return Result.ok()
	var guard: Dictionary = load_guard_state()
	var installed: Array = guard.get("installed_packs", []) as Array
	if not installed.has(pack_str):
		return Result.ok()
	installed.erase(pack_str)
	guard["installed_packs"] = installed
	return save_guard_state(guard)


## 删除沙盒中指定分包的落盘文件与未完成 .part 残片。
func delete_pack_files(file_name: String) -> Result:
	var pack_path: String = get_pack_path(file_name)
	var part_path: String = get_staging_part_path(file_name)
	if FileIO.file_exists(part_path):
		FileIO.remove_file(part_path)
	if FileIO.file_exists(pack_path):
		var rm_res: Result = FileIO.remove_file(pack_path)
		if rm_res.is_err():
			return Result.err_code(PatchState.ERR_STORE_IO, "Failed to delete pack file: %s" % file_name)
	return Result.ok()


## 读取全部已登记的本地按需分包标识列表。
func get_installed_packs() -> Array[StringName]:
	var guard: Dictionary = load_guard_state()
	var out: Array[StringName] = []
	for item: Variant in guard.get("installed_packs", []) as Array:
		var pack_str: String = str(item).strip_edges()
		if not pack_str.is_empty():
			out.append(StringName(pack_str))
	return out


## 原子落盘看门狗计数、黑名单与已装按需分包状态。
func save_guard_state(state: Dictionary) -> Result:
	var layout_res: Result = ensure_layout()
	if layout_res.is_err():
		return layout_res
	var path: String = _root_dir.path_join(_FILE_BOOT_GUARD)
	var write_res: Result = FileIO.write_json(path, state, false, true)
	if write_res.is_err():
		return Result.err_code(PatchState.ERR_STORE_IO, "Failed to save boot guard state.")
	return Result.ok()


## 记录一次冷启动尝试；未确认次数触达上限时自动回滚至上一健康清单并拉黑故障序列号。
func record_boot_attempt(max_unconfirmed_boots: int) -> Result:
	var active: PatchManifest = load_active_manifest()
	if active == null:
		return Result.ok({"rolled_back": false, "unconfirmed_boots": 0, "blacklisted_seq": -1})
	var guard: Dictionary = load_guard_state()
	var attempts: int = int(guard.get("unconfirmed_boots", 0)) + 1
	if attempts >= maxi(1, max_unconfirmed_boots):
		return _rollback_active_to_last_good(active, guard)
	guard["unconfirmed_boots"] = attempts
	var save_res: Result = save_guard_state(guard)
	if save_res.is_err():
		return save_res
	return Result.ok({"rolled_back": false, "unconfirmed_boots": attempts, "blacklisted_seq": -1})


## 确认本次启动健康，清零看门狗计数、晋升当前生效清单为健康备份并清理陈旧分包。
func confirm_boot_healthy() -> Result:
	var guard: Dictionary = load_guard_state()
	guard["unconfirmed_boots"] = 0
	var save_res: Result = save_guard_state(guard)
	if save_res.is_err():
		return save_res
	var promote_res: Result = _promote_active_to_last_good()
	if promote_res.is_err():
		return promote_res
	var pruned: int = gc_unused_packs()
	return Result.ok({"pruned_count": pruned})


func _promote_active_to_last_good() -> Result:
	var active_json: String = _root_dir.path_join(_FILE_ACTIVE_MANIFEST)
	if not FileIO.file_exists(active_json):
		return Result.ok()
	var read_json: Result = FileIO.read_bytes(active_json)
	if read_json.is_ok():
		var write_good: Result = FileIO.write_bytes(
			_root_dir.path_join(_FILE_LAST_GOOD_MANIFEST),
			read_json.value as PackedByteArray,
			true
		)
		if write_good.is_err():
			return Result.err_code(PatchState.ERR_STORE_IO, "Failed to promote last_good manifest.")
	var active_sig: String = _root_dir.path_join(_FILE_ACTIVE_SIG)
	if FileIO.file_exists(active_sig):
		var read_sig: Result = FileIO.read_bytes(active_sig)
		if read_sig.is_ok():
			FileIO.write_bytes(_root_dir.path_join(_FILE_LAST_GOOD_SIG), read_sig.value as PackedByteArray, true)
	return Result.ok()


## 安全清理既不被 active 清单也不被 last_good 清单引用的陈旧分包文件。
func gc_unused_packs() -> int:
	var packs_dir: String = get_packs_dir()
	if not SandboxFS.dir_exists(packs_dir):
		return 0
	var keep_files: Dictionary = {}
	var active: PatchManifest = load_active_manifest()
	if active != null:
		for f: String in active.get_all_files():
			keep_files[f.get_file()] = true
	var last_good: PatchManifest = load_last_good_manifest()
	if last_good != null:
		for f: String in last_good.get_all_files():
			keep_files[f.get_file()] = true
	var pruned: int = 0
	for file_name: String in SandboxFS.list_files(packs_dir, false):
		if not keep_files.has(file_name):
			var rm_res: Result = FileIO.remove_file(packs_dir.path_join(file_name))
			if rm_res.is_ok():
				pruned += 1
	return pruned


func _rollback_active_to_last_good(active: PatchManifest, guard: Dictionary) -> Result:
	var blacklisted: Array = guard.get("blacklisted_seqs", []) as Array
	if not blacklisted.has(active.release_seq):
		blacklisted.append(active.release_seq)
	guard["blacklisted_seqs"] = blacklisted
	guard["unconfirmed_boots"] = 0
	var good_json: String = _root_dir.path_join(_FILE_LAST_GOOD_MANIFEST)
	var good_sig: String = _root_dir.path_join(_FILE_LAST_GOOD_SIG)
	var active_json: String = _root_dir.path_join(_FILE_ACTIVE_MANIFEST)
	var active_sig: String = _root_dir.path_join(_FILE_ACTIVE_SIG)
	if FileIO.file_exists(good_json):
		var bytes_res: Result = FileIO.read_bytes(good_json)
		if bytes_res.is_ok():
			FileIO.write_bytes(active_json, bytes_res.value as PackedByteArray, true)
		if FileIO.file_exists(good_sig):
			var sig_res: Result = FileIO.read_bytes(good_sig)
			if sig_res.is_ok():
				FileIO.write_bytes(active_sig, sig_res.value as PackedByteArray, true)
	else:
		# 不存在历史健康备份时直接清除 active 清单，退回随包底包安全启动
		FileIO.remove_file(active_json)
		FileIO.remove_file(active_sig)
	var save_res: Result = save_guard_state(guard)
	if save_res.is_err():
		return save_res
	return Result.ok({"rolled_back": true, "unconfirmed_boots": 0, "blacklisted_seq": active.release_seq})


func _load_manifest_pair(json_name: String, sig_name: String) -> PatchManifest:
	if _root_dir.is_empty():
		return null
	var json_path: String = _root_dir.path_join(json_name)
	if not FileIO.file_exists(json_path):
		return null
	var json_res: Result = FileIO.read_bytes(json_path)
	if json_res.is_err():
		return null
	var sig_bytes: PackedByteArray = PackedByteArray()
	var sig_path: String = _root_dir.path_join(sig_name)
	if FileIO.file_exists(sig_path):
		var sig_res: Result = FileIO.read_bytes(sig_path)
		if sig_res.is_ok():
			sig_bytes = sig_res.value as PackedByteArray
	var parse_res: Result = PatchManifest.from_bytes(json_res.value as PackedByteArray, sig_bytes)
	return parse_res.value as PatchManifest if parse_res.is_ok() else null
#endregion
