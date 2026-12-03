class_name PatchPlan
extends RefCounted

## 差异规划结果与待执行热更事务快照。

#region Plan Fields
## 本次差异规划依据的远端已验签清单快照。
var remote_manifest: PatchManifest = null

## 规划前本地已生效或首包基线的发版序列号。
var local_release_seq: int = 0

## 本次计划目标升级到的远端发版序列号。
var target_release_seq: int = 0

## 本地缺失或哈希不一致、需要从远端下载的分包有序列表。
var packs_to_download: Array[PatchPackEntry] = []

## 下载或本地校验通过后，需要在当前进程按拓扑顺序热挂载的分包列表。
var packs_to_mount: Array[PatchPackEntry] = []

## 本次计划全部待下载分包的累计字节总数。
var total_download_bytes: int = 0

## 本次变更集是否包含需重启生效的底层分包或当前进程已加载模块。
var restart_required: bool = false

## 本次检更是否命中远端整包强更基线，为 true 时禁止执行热更。
var force_update_required: bool = false

## 若远端版本因位于本机崩溃熔断黑名单而被跳过，记录被跳过的发版序列号；未跳过时为 -1。
var skipped_blacklisted_seq: int = -1
#endregion


## 判断本次计划是否存在任意待下载或待热挂载分包。
func has_changes() -> bool:
	return not packs_to_download.is_empty() or not packs_to_mount.is_empty()


## 提取全部待下载分包的唯一标识数组。
func get_pack_ids_to_download() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for entry: PatchPackEntry in packs_to_download:
		ids.append(entry.id)
	return ids


## 提取全部待热挂载分包的唯一标识数组。
func get_pack_ids_to_mount() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for entry: PatchPackEntry in packs_to_mount:
		ids.append(entry.id)
	return ids
