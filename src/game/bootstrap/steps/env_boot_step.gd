class_name EnvBootStep
extends BaseBootStep

## 运维环境预设解析与全服务配置下发步骤。
##
## 定位：从 App.env 当前激活的环境预设中提取 AppEnvConfig，并将策略一次性下发至各框架门面。
## 核心流程：解析当前生效预设 -> 校验 AppEnvConfig -> 下发日志/网络/鉴权/存档加密配置 -> 绑定 ShieldRuntime 与热更配置。
## 依赖边界：归属 src/game/bootstrap/steps，严禁硬编码明文加密口令、裸 user:// 路径或运行时目录枚举。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"env"

## 默认环境预设切换注册表资源路径。
const DEFAULT_REGISTRY_PATH: String = "res://src/game/bootstrap/configs/env_registry.tres"

## 环境配置装配日志标签。
const _LOG_TAG: String = "BootEnv"

## 非发布构建兜底读取核心存档加密口令的环境变量名。
const _ENV_VAR_SAVE_PASSPHRASE: String = "APP_SAVE_PASSPHRASE"

## 环境预设资源缺失或类型不合法错误码。
const _ERR_LOAD_FAILED: String = "Boot.EnvLoadFailed"

## 发布构建启用存档加密但未注入密钥提供器时的熔断错误码。
const _ERR_MISSING_PASSPHRASE: String = "Boot.MissingSavePassphrase"
#endregion


#region BaseBootStep Contract
## 返回环境装配步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 加载当前激活的环境预设配置并一次性下发至全部依赖子系统。
func execute_async(ctx: BootContext) -> Result:
	var env_res: Result = _resolve_env_config(ctx)
	if env_res.is_err():
		return env_res
	var env_cfg: AppEnvConfig = env_res.value as AppEnvConfig
	ctx.env_config = env_cfg

	_apply_logger_and_network(env_cfg)
	var enc_res: Result = _apply_storage_encryption(ctx, env_cfg)
	if enc_res.is_err():
		return enc_res

	var patch_res: Result = _apply_patch_config(env_cfg)
	if patch_res.is_err():
		return patch_res

	if App.logger != null:
		App.logger.info(_LOG_TAG, "Applied env preset id=%s patch=%s remote_auth=%s" % [
			String(App.env.get_env_id()), str(env_cfg.patch_enabled), str(env_cfg.remote_auth_enabled)
		])
	return Result.ok()
#endregion


#region Internal Wiring
## 从上下文覆写或 App.env 预设注册表中解析当前生效的 AppEnvConfig。
func _resolve_env_config(ctx: BootContext) -> Result:
	if ctx.env_config != null:
		App.env.register_preset(ctx.env_config, true)
		return Result.ok(ctx.env_config)
	if App.env.get_registry() == null:
		var load_res: Result = App.env.load_registry(DEFAULT_REGISTRY_PATH)
		if load_res.is_err():
			return Result.err_code(_ERR_LOAD_FAILED, load_res.error_message())
	var active: AppEnvConfig = App.env.get_preset() as AppEnvConfig
	if active == null:
		return Result.err_code(_ERR_LOAD_FAILED, "Active EnvPreset is missing or not an AppEnvConfig.")
	return Result.ok(active)


## 下发日志最低级别、默认网络主地址与独立鉴权域网关路径。
func _apply_logger_and_network(env_cfg: AppEnvConfig) -> void:
	if App.logger != null:
		App.logger.min_level = env_cfg.min_log_level
	if App.net != null:
		App.net.set_base_url(env_cfg.get_endpoint(AppEnvConfig.DEFAULT_SERVICE_ID))
	if App.auth != null:
		App.auth.set_remote_gateway_enabled(
			env_cfg.remote_auth_enabled,
			env_cfg.resolve_url(env_cfg.auth_exchange_endpoint, AppEnvConfig.AUTH_SERVICE_ID, false),
			env_cfg.resolve_url(env_cfg.auth_refresh_endpoint, AppEnvConfig.AUTH_SERVICE_ID, false)
		)


## 下发核心存档加密与压缩策略，发布构建缺失口令时 fail-closed 阻断启动。
func _apply_storage_encryption(ctx: BootContext, env_cfg: AppEnvConfig) -> Result:
	if App.storage == null:
		return Result.ok()
	if not env_cfg.save_encryption_enabled:
		App.storage.clear_save_encryption()
		return Result.ok()

	var passphrase: String = _resolve_save_passphrase(ctx, env_cfg)
	if passphrase.is_empty():
		if App.env.is_release_build():
			return Result.err_code(
				_ERR_MISSING_PASSPHRASE,
				"Save encryption enabled without passphrase provider in release build."
			)
		if App.logger != null:
			App.logger.warn(_LOG_TAG, "Save encryption enabled without passphrase; skipped in non-release build.")
		App.storage.clear_save_encryption()
		return Result.ok()

	App.storage.set_save_encryption(
		passphrase,
		env_cfg.save_bind_device,
		env_cfg.save_auto_compress,
		env_cfg.save_allow_plaintext_fallback
	)
	return Result.ok()


## 按注入回调优先、非发布态环境变量回退顺序获取核心存档主口令。
func _resolve_save_passphrase(ctx: BootContext, env_cfg: AppEnvConfig) -> String:
	if ctx.save_passphrase_provider.is_valid():
		return str(ctx.save_passphrase_provider.call(env_cfg)).strip_edges()
	if not App.env.is_release_build():
		return OS.get_environment(_ENV_VAR_SAVE_PASSPHRASE).strip_edges()
	return ""


## 注册 ShieldRuntime 与 Addressables 桥接钩子并向 App.patch 下发强类型热更配置。
func _apply_patch_config(env_cfg: AppEnvConfig) -> Result:
	Addressables.configure_hooks(
		_ensure_addressable_group_async,
		_unmount_addressable_group,
		_load_addressable_asset_async,
		_release_addressable_asset
	)
	Addressables.reload_catalog()
	if App.patch == null:
		return Result.ok()
	App.patch.set_default_hooks(
		_mount_verified_pack,
		ShieldRuntime.verify_manifest_signature
	)
	return App.patch.configure(env_cfg.to_patch_config(App.env.get_platform_name()))


## 适配 PatchConfig 两参数挂载回调至 ShieldRuntime 按包水位验签挂载接口。
static func _mount_verified_pack(pack_path: String, entry: PatchPackEntry) -> bool:
	var pack_id: String = entry.id if entry != null else ""
	return ShieldRuntime.mount_verified_patch(pack_path, pack_id)


## 桥接寻址分包就绪请求至 App.patch，本地离线未启用热更时直接放行。
static func _ensure_addressable_group_async(group_id: StringName) -> bool:
	if App.patch == null or not App.patch.get_diagnostics().get("enabled", false):
		return true
	var res: Result = await App.patch.ensure_pack_ready_async(group_id)
	if res.is_ok():
		App.patch.mark_pack_loaded(group_id)
		return true
	return false


## 桥接纯资源分包运行期热卸载请求至底层加密 VFS 与补丁沙盒。
static func _unmount_addressable_group(group_id: StringName) -> bool:
	return ShieldRuntime.unmount_verified_patch(String(group_id))


## 桥接寻址底层加载请求至框架统一并发缓存服务 App.asset。
static func _load_addressable_asset_async(vpath: String) -> Resource:
	if App.asset == null:
		return ResourceLoader.load(vpath)
	var cached: Resource = App.asset.get_cached(vpath)
	if cached != null:
		return cached
	var res: Result = await App.asset.load(vpath)
	return res.value as Resource if res.is_ok() else null


## 桥接寻址资产缓存释放通知至 App.asset。
static func _release_addressable_asset(vpath: String) -> void:
	if App.asset != null:
		App.asset.release(vpath)
#endregion
