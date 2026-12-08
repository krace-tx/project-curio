@abstract
class_name BaseStorageSystem
extends RefCounted

## 本地原子加密持久化与云端同步公开门面契约。
##
## 定位：归属 framework/platform/storage，为业务层提供基于 StorageItem 元数据的本地原子读写、版本迁移与显式云盘同步接口。
## 核心流程：L1 BudgetCache 深拷贝快取 -> L2 磁盘 .tmp 原子落盘与 .bak 自愈加解密 -> 可选 CloudStorageBackend 云端推拉。
## 依赖边界：仅依赖 StorageItem 与 Result，对外通过 App.storage 暴露。

#region Error Codes
## 目标 StorageItem 未注册绑定或标识非法。
const ERR_UNBOUND_ITEM: String = "Storage.UnboundItem"
## 读写参数非法或载荷类型不匹配。
const ERR_INVALID_PARAM: String = "Storage.InvalidParam"
## 指定条目在目标存储介质中不存在。
const ERR_NOT_FOUND: String = "Storage.NotFound"
## 本地磁盘读写、备份或原子重命名失败。
const ERR_IO_ERROR: String = "Storage.IOError"
## JSON 反序列化或序列化失败。
const ERR_PARSE_ERROR: String = "Storage.ParseError"
## 文件 MD5 摘要校验不匹配。
const ERR_HASH_MISMATCH: String = "Storage.HashMismatch"
## 加密存档解密失败或密文信封被篡改。
const ERR_DECRYPT_FAILED: String = "Storage.DecryptFailed"
## 单条数据体积超出内存预算缓存上限。
const ERR_MEMORY_LIMIT_EXCEEDED: String = "Storage.MemoryLimitExceeded"
## 云端网络服务或 Steam Cloud 不可用。
const ERR_REMOTE_UNAVAILABLE: String = "Storage.RemoteUnavailable"
## 等待进行中的异步写入任务完成超时。
const ERR_FLUSH_TIMEOUT: String = "Storage.FlushTimeout"
## 注册存档版本迁移函数时参数非法。
const ERR_INVALID_MIGRATION: String = "Storage.InvalidMigration"
## 存档版本号高于当前客户端支持的最高版本。
const ERR_VERSION_TOO_NEW: String = "Storage.VersionTooNew"
## 版本迁移链执行步数超过上限。
const ERR_MIGRATION_LOOP: String = "Storage.MigrationLoop"
## 缺失从旧版本到目标版本的中间迁移步骤。
const ERR_MIGRATION_MISSING: String = "Storage.MigrationMissing"
## 版本迁移回调函数执行返回错误。
const ERR_MIGRATION_FAILED: String = "Storage.MigrationFailed"
## 版本迁移回调函数未返回合法字典结构。
const ERR_MIGRATION_INVALID_OUTPUT: String = "Storage.MigrationInvalidOutput"
#endregion


#region Configuration & Cache Management
## 注册绑定一个 StorageItem 存储项元数据。
@abstract
func bind(item: StorageItem) -> void


## 检查指定键标识是否已注册绑定。
@abstract
func is_bound(key_id: StringName) -> bool


## 获取已绑定的 StorageItem，未绑定时返回 null。
@abstract
func get_bound_item(key_id: StringName) -> StorageItem


## 释放指定键占用的 L1 内存缓存槽位。
@abstract
func release(key_id: String) -> void


## 清空全部 L1 内存缓存、版本迁移表与绑定项。
@abstract
func clear() -> void


## 为指定键注册单步存档结构版本迁移回调。
@abstract
func register_migration(
	key_id: StringName,
	from_version: int,
	to_version: int,
	migrate_fn: Callable
) -> Result


## 配置全局核心存档的透明加密与压缩策略。
@abstract
func set_save_encryption(
	passphrase: String,
	bind_device: bool = true,
	auto_compress: bool = true,
	allow_plaintext_fallback: bool = false
) -> void


## 关闭并清空全局核心存档加密策略与派生密钥缓存。
@abstract
func clear_save_encryption() -> void


## 查询当前是否已启用全局核心存档加密策略。
@abstract
func is_save_encryption_enabled() -> bool


## 等待所有进行中的异步写入与后台云端推送完成。
@abstract
func flush_async(timeout_seconds: float = 3.0) -> Result


## 获取存储系统运行时诊断快照字典。
@abstract
func get_diagnostics() -> Dictionary
#endregion


#region Local Persistence & Cloud Sync
## 异步读取本地数据，优先命中 L1 深拷贝缓存，未命中则读取 L2 磁盘并自动执行版本迁移与缓存回填。
@abstract
func read_async(target: Variant) -> Result


## 异步写入本地数据，同键自动串行排队落盘，若条目配置了云端目标则在后台异步推送。
@abstract
func write_async(target: Variant, data: Variant) -> Result


## 显式从远端云盘或 Steam Cloud 拉取数据，自动执行版本迁移并回写本地磁盘与内存缓存。
@abstract
func pull_cloud_async(target: Variant) -> Result


## 显式将指定载荷或当前本地已存数据推送至远端云盘或 Steam Cloud。
@abstract
func push_cloud_async(target: Variant, data: Variant = null) -> Result


## 异步清理指定条目的本地内存缓存及磁盘主文件、备份与临时文件。
@abstract
func delete_async(target: Variant) -> Result


## 检查指定条目是否存在本地缓存或磁盘持久化文件。
@abstract
func has(target: Variant) -> Result
#endregion
