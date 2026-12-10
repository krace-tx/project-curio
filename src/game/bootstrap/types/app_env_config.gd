@tool
class_name AppEnvConfig
extends EnvPreset

## 运维部署环境预设配置资源。
##
## 定位：继承 EnvPreset，承载各环境预设下的日志级别、多域名网络端点、鉴权、存档加密与热更策略。
## 核心流程：登记于 EnvRegistry 快捷切换资源中，由 EnvBootStep 读取当前激活预设并下发至各框架门面。
## 依赖边界：归属 src/game/bootstrap/types，仅依赖 EnvPreset、LogLevel 与 PatchConfig，严禁硬编码明文加密口令或业务路径。

#region Constants
## 默认主 API 网关服务标识。
const DEFAULT_SERVICE_ID: StringName = &"api"

## 独立鉴权网关服务标识。
const AUTH_SERVICE_ID: StringName = &"auth"
#endregion


#region Exports
@export_group("Runtime")
## 当前部署档位生效的最低日志输出级别。
@export_enum("DEBUG:0", "INFO:1", "WARN:2", "ERROR:3") var min_log_level: int = LogLevel.DEBUG

@export_group("Network & Auth")
## 默认主后端 API 基础地址，单机项目可留空。
@export var api_base_url: String = ""

## 分域多主机命名端点映射表，例如 auth、cdn、telemetry、ws，未命中时可按需回退主地址。
@export var service_endpoints: Dictionary[StringName, String] = {}

## 是否启用远端自建鉴权网关换票与续期。
@export var remote_auth_enabled: bool = false

## 远端鉴权换票接口相对路径或完整地址。
@export var auth_exchange_endpoint: String = "/v1/auth/exchange"

## 远端鉴权令牌刷新接口相对路径或完整地址。
@export var auth_refresh_endpoint: String = "/v1/auth/refresh"

@export_group("Storage Encryption")
## 是否启用核心存档全局 AES-256 加密，具体口令由运行时密钥提供器注入。
@export var save_encryption_enabled: bool = false

## 是否将核心存档派生密钥绑定当前设备硬件指纹。
@export var save_bind_device: bool = true

## 是否在加密落盘前自动启用 ZSTD 内存帧压缩。
@export var save_auto_compress: bool = true

## 是否允许兼容读取未加密历史明文旧档并在下次落盘升级为密文。
@export var save_allow_plaintext_fallback: bool = false

@export_group("Patch")
## 是否启用本地补丁看门狗自检与分包热更新流程。
@export var patch_enabled: bool = false

## 与当前客户端构建绑定的热更新指纹标识。
@export var patch_build_id: String = ""

## 远端热更新清单主备镜像基础地址列表。
@export var patch_manifest_urls: PackedStringArray = PackedStringArray()

## 拉取远端清单失败时是否允许回退使用本地已生效版本。
@export var patch_allow_offline_fallback: bool = true

## 连续未确认健康启动触发自动回滚的最大次数阈值。
@export_range(1, 10, 1) var patch_max_unconfirmed_boots: int = 2
#endregion


#region Endpoint Resolution
## 获取指定服务标识对应的标准化基础地址，未命中时按开关决定是否回退主地址 api_base_url。
func get_endpoint(
	service_id: StringName = DEFAULT_SERVICE_ID,
	fallback_to_default: bool = true
) -> String:
	var explicit: String = _normalize_base_url(_lookup_endpoint(service_id))
	if not explicit.is_empty():
		return explicit
	if fallback_to_default or service_id.is_empty() or service_id == DEFAULT_SERVICE_ID:
		return _normalize_base_url(api_base_url)
	return ""


## 将相对路径与目标服务基础地址安全拼接为完整请求地址；若传入已是完整协议地址则原样返回。
func resolve_url(
	path_or_url: String,
	service_id: StringName = DEFAULT_SERVICE_ID,
	fallback_to_default: bool = true
) -> String:
	var cleaned: String = path_or_url.strip_edges()
	if cleaned.is_empty() or _is_absolute_url(cleaned):
		return cleaned
	var base: String = get_endpoint(service_id, fallback_to_default)
	if base.is_empty():
		return cleaned
	return base + (cleaned if cleaned.begins_with("/") else "/" + cleaned)
#endregion


#region Conversion Helpers
## 将当前环境档案中的热更新字段转换为可下发至 App.patch 的强类型 PatchConfig。
func to_patch_config(platform_name: String) -> PatchConfig:
	var cfg := PatchConfig.new()
	cfg.enabled = patch_enabled
	cfg.build_id = patch_build_id.strip_edges()
	cfg.platform = platform_name.strip_edges()
	cfg.manifest_urls = patch_manifest_urls.duplicate()
	cfg.allow_offline_fallback = patch_allow_offline_fallback
	cfg.max_unconfirmed_boots = maxi(1, patch_max_unconfirmed_boots)
	return cfg


## 查询命名端点映射表中的原始地址字符串，未配置时返回空串。
func _lookup_endpoint(service_id: StringName) -> String:
	if service_id.is_empty() or not service_endpoints.has(service_id):
		return ""
	return service_endpoints[service_id]


## 裁剪首尾空白并去除末尾多余斜杠以保证拼接幂等。
static func _normalize_base_url(raw: String) -> String:
	return raw.strip_edges().trim_suffix("/")


## 判断输入地址是否已包含完整 HTTP 或 WebSocket 协议头。
static func _is_absolute_url(url: String) -> bool:
	var lower: String = url.to_lower()
	return (
		lower.begins_with("http://")
		or lower.begins_with("https://")
		or lower.begins_with("ws://")
		or lower.begins_with("wss://")
	)
#endregion
