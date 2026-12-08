class_name StorageItem
extends Resource

## 存储条目（元数据与多级路由策略契约）。[br]
##
## 定义单个业务数据实体在全生命周期中的多级存储策略（L1 内存 TTL、L2 磁盘路径/容灾/压缩/加密、L3 云端接口及 Schema 版本号）。[br]
## 业务层统一通过语义工厂 [method for_config]（映射至 [code]user://config/<domain>/<subject>.json[/code]）或
## [method for_save]（映射至 [code]user://saves/<domain>/<subject>.<ext>[/code]）构造，确保一级生命周期分区与二级架构域 1:1 镜像隔离。

#region Settings
@export var key_id: StringName = &""      ## 资源的全局唯一命名空间标识（标准格式：&"<domain>:<subject>"，如 &"shared:player_profile"）

@export_group("Disk Settings")
@export var disk_path: String = ""        ## 本地持久化路径，为空则仅驻留内存不落盘
@export var use_backup: bool = true       ## 是否启用 .tmp 原子写 + .bak 容灾备份与损坏自愈（默认开启）
@export var compressed: bool = false      ## 是否使用 ZSTD 算法压缩落盘（适用于体积较大的关卡快照或配置缓存）
@export var encryption_key: String = ""   ## 单项显式指定的 AES-256 加密口令（非空时优先于全局存档加密策略生效）
@export var use_global_encryption: bool = false ## 是否继承 App.storage 全局存档加密与压缩策略（for_save 默认开启，for_config 默认关闭）
@export var expected_md5: String = ""     ## FILE 载荷模式下可选的 32 位十六进制 MD5 完整性校验码

@export_group("Remote Settings")
@export var remote_url: String = ""       ## 远端拉取或推送接口的 URL（支持相对路径、完整 http(s):// 地址，或 steam://<cloud_file> 协议）
@export var steam_cloud_file: String = "" ## Steam Cloud (ISteamRemoteStorage) 远端文件名（如 "shared/player_profile.json"）
@export_enum("GET", "POST", "PUT") var method: String = "GET" ## 远端默认请求方法
@export_enum("JSON", "FILE") var payload_type: String = "JSON" ## 数据载荷格式（JSON 字典/数组 或 FILE 二进制字节流）

@export_group("Memory Settings")
@export var memory_ttl: float = -1.0      ## L1 内存中存活时长（秒），-1.0 为常驻不过期，0.0 使用缓存池默认 TTL

@export_group("Schema & Migration")
@export var schema_version: int = 0       ## 数据格式版本号（0 表示不启用版本校验；>=1 时对 JSON Dictionary 自动注入并校验 _schema_version）
#endregion


func _init(
	p_key_id: StringName = &"",
	p_disk_path: String = "",
	p_schema_version: int = 0,
	p_memory_ttl: float = -1.0
) -> void:
	key_id = p_key_id
	disk_path = p_disk_path.strip_edges()
	schema_version = maxi(0, p_schema_version)
	memory_ttl = p_memory_ttl


#region Semantic Domain Factories
## 按「二级架构域 + 主体名」合成全局唯一的存储键标识（格式：[code]&"<domain>:<subject>"[/code]）。
static func make_key(domain: StringName, subject: String) -> StringName:
	var clean_domain := String(domain).strip_edges()
	var clean_subject := subject.strip_edges().trim_prefix("/").trim_suffix("/")
	return StringName("%s:%s" % [clean_domain, clean_subject])


## 构造设备级本地配置存储项，映射至 [constant SandboxFS.USER_CONFIG_DIR] 下二级域目录。[br]
## 物理路径固定为 [code]user://config/<domain>/<subject>.json[/code]，保持明文 JSON 且不随云存档跨设备覆盖。[br]
## [param domain] 二级领域标识，对齐所属业务模块域。[br]
## [param subject] 配置文件主体名，不含扩展名。[br]
## [param p_schema_version] 配置结构版本号，默认 [code]1[/code]。[br]
## [param p_memory_ttl] L1 内存缓存存活秒数，默认 [code]-1.0[/code] 表示常驻。
static func for_config(
	domain: StringName,
	subject: String,
	p_schema_version: int = 1,
	p_memory_ttl: float = -1.0
) -> StorageItem:
	var clean_domain := String(domain).strip_edges()
	var clean_subject := subject.strip_edges().get_basename()
	var full_path := "%s/%s/%s.json" % [SandboxFS.USER_CONFIG_DIR, clean_domain, clean_subject]
	return StorageItem.new(make_key(domain, clean_subject), full_path, p_schema_version, p_memory_ttl)


## 构造玩家核心存档存储项，映射至 [constant SandboxFS.USER_SAVES_DIR] 下二级域目录。[br]
## 物理路径固定为 [code]user://saves/<domain>/<subject>.<ext>[/code]，默认开启 [member use_global_encryption] 继承全局压缩与加密策略，并纳入 `.tmp/.bak` 容灾自愈与云存档同步。[br]
## [param domain] 二级领域标识，对齐所属业务模块域。[br]
## [param subject] 存档文件主体名，不含扩展名。[br]
## [param p_schema_version] 存档结构版本号，默认 [code]1[/code]。[br]
## [param ext] 扩展名，默认 [code]"sav"[/code]。[br]
## [param p_memory_ttl] L1 内存缓存存活秒数，默认 [code]-1.0[/code] 表示常驻。
static func for_save(
	domain: StringName,
	subject: String,
	p_schema_version: int = 1,
	ext: String = "sav",
	p_memory_ttl: float = -1.0
) -> StorageItem:
	var clean_domain := String(domain).strip_edges()
	var clean_subject := subject.strip_edges().get_basename()
	var clean_ext := ext.strip_edges().trim_prefix(".")
	if clean_ext.is_empty():
		clean_ext = "sav"
	var full_path := "%s/%s/%s.%s" % [SandboxFS.USER_SAVES_DIR, clean_domain, clean_subject, clean_ext]
	var item := StorageItem.new(make_key(domain, clean_subject), full_path, p_schema_version, p_memory_ttl)
	item.use_global_encryption = true
	return item
#endregion


#region Fluent Builders
## 链式设置本地磁盘路径与是否启用 `.bak` 容灾备份。
func with_disk(p_disk_path: String, p_use_backup: bool = true) -> StorageItem:
	disk_path = p_disk_path.strip_edges()
	use_backup = p_use_backup
	return self


## 链式配置远端 HTTP(S) URL、请求方法与载荷类型。
func with_remote(p_remote_url: String, p_method: String = "GET", p_payload_type: String = "JSON") -> StorageItem:
	remote_url = p_remote_url.strip_edges()
	method = p_method.strip_edges().to_upper()
	payload_type = p_payload_type.strip_edges().to_upper()
	return self


## 链式开启 Steam Cloud (`ISteamRemoteStorage`) 云存档同步支持。[br]
## - 可单独调用（自动将 [member remote_url] 设为 [code]steam://<cloud_file>[/code]）；[br]
## - 也可与 [method with_remote] 组合调用（实现「自建 HTTP 后端云存档 + Steam Cloud 双通道镜像备份与降级回退」）。[br]
## [param p_cloud_filename] Steam Cloud 远端相对文件名（为空时自动截取 [member disk_path] 在 [code]user://saves/[/code] 下的相对路径）。
func with_steam_cloud(p_cloud_filename: String = "") -> StorageItem:
	var resolved_name := p_cloud_filename.strip_edges().trim_prefix("/")
	if resolved_name.is_empty():
		var saves_prefix := SandboxFS.USER_SAVES_DIR + "/"
		if disk_path.begins_with(saves_prefix):
			resolved_name = disk_path.trim_prefix(saves_prefix)
		elif disk_path.begins_with("user://"):
			resolved_name = disk_path.trim_prefix("user://")
		else:
			resolved_name = String(key_id).replace(":", "/") + ".json"
	steam_cloud_file = resolved_name
	if remote_url.is_empty():
		remote_url = "steam://%s" % resolved_name
	return self


## 链式配置 L1 内存存活时长（秒，`-1.0` 常驻）。
func with_memory_ttl(p_ttl_sec: float) -> StorageItem:
	memory_ttl = p_ttl_sec
	return self


## 链式配置存档格式版本号（`>= 1` 时自动启用 `_schema_version` 校验与迁移链）。
func with_schema_version(p_version: int) -> StorageItem:
	schema_version = maxi(0, p_version)
	return self


## 链式开启或关闭本地磁盘 ZSTD 压缩。
func with_compression(p_enabled: bool = true) -> StorageItem:
	compressed = p_enabled
	return self


## 链式设置单项专属的本地磁盘 AES-256 加密密钥（优先级高于全局存档加密策略）。
func with_encryption(p_password: String) -> StorageItem:
	encryption_key = p_password
	return self


## 链式显式豁免当前条目的本地加密（同时清空单项密钥并关闭全局存档加密继承，强制保持明文落盘）。
func without_encryption() -> StorageItem:
	encryption_key = ""
	use_global_encryption = false
	return self


## 链式开启绑定当前设备硬件指纹（[method OS.get_unique_id]）的单项 AES-256 加密密钥派生（防跨设备拷贝替档）。[br]
## 注：若已在启动期调用 [method BaseStorageSystem.set_save_encryption] 开启全局硬件绑定加密，所有 [method for_save] 条目会自动继承，无需逐个调用本方法。[br]
## [param p_passphrase] 应用主密钥口令。[br]
## [param p_salt] 可选领域盐值（为空时默认使用当前条目的 [member key_id]）。
func with_device_encryption(p_passphrase: String, p_salt: String = "") -> StorageItem:
	var salt_key := p_salt if not p_salt.is_empty() else String(key_id)
	encryption_key = CryptoDigest.derive_passphrase(p_passphrase, salt_key, true)
	return self


## 链式设置 FILE 载荷的预期 MD5 校验码。
func with_expected_md5(p_md5: String) -> StorageItem:
	expected_md5 = p_md5.strip_edges().to_lower()
	return self
#endregion
