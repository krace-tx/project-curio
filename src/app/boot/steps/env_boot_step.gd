class_name EnvBootStep
extends BaseBootStep

## 运维环境档案加载与全服务配置下发步骤。
##
## 定位：按 App.env 探测到的部署档位加载静态映射的 env_*.tres，并将策略一次性下发至各框架门面。
## 核心流程：解析档位路径 -> 加载 AppEnvConfig -> 下发日志/网络/鉴权/存档加密配置 -> 绑定 ShieldRuntime 与热更配置。
## 依赖边界：归属 src/app/boot/steps，严禁硬编码明文加密口令、裸 user:// 路径或运行时目录枚举。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"env"

## 环境配置装配日志标签。
const _LOG_TAG: String = "BootEnv"

## 非发布构建兜底读取核心存档加密口令的环境变量名。
const _ENV_VAR_SAVE_PASSPHRASE: String = "APP_SAVE_PASSPHRASE"

## 档位环境档案资源缺失或类型不合法错误码。
const _ERR_LOAD_FAILED: String = "Boot.EnvLoadFailed"

## 发布构建启用存档加密但未注入密钥提供器时的熔断错误码。
const _ERR_MISSING_PASSPHRASE: String = "Boot.MissingSavePassphrase"

## 静态精确映射四档位环境档案路径，兼容加密打包后禁枚举规则。
const _ENV_PROFILE_PATHS: Dictionary = {
	EnvType.Tier.LOCAL: "res://src/app/boot/configs/env_local.tres",
	EnvType.Tier.DEV: "res://src/app/boot/configs/env_dev.tres",
	EnvType.Tier.STAGING: "res://src/app/boot/configs/env_staging.tres",
	EnvType.Tier.PROD: "res://src/app/boot/configs/env_prod.tres",
}
#endregion


#region BaseBootStep Contract
## 返回环境装配步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 加载当前档位对应的环境配置并一次性下发至全部依赖子系统。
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
		App.logger.info(_LOG_TAG, "Applied env profile tier=%s patch=%s remote_auth=%s" % [
			App.env.get_tier_name(), str(env_cfg.patch_enabled), str(env_cfg.remote_auth_enabled)
		])
	return Result.ok()
#endregion


#region Internal Wiring
## 按当前部署档位加载环境档案资源，已预注入 ctx.env_config 时直接复用。
func _resolve_env_config(ctx: BootContext) -> Result:
	if ctx.env_config != null:
		return Result.ok(ctx.env_config)
	var tier: EnvType.Tier = App.env.get_tier()
	var profile_path: String = str(_ENV_PROFILE_PATHS.get(tier, _ENV_PROFILE_PATHS[EnvType.Tier.LOCAL]))
	if not ResourceLoader.exists(profile_path):
		return Result.err_code(_ERR_LOAD_FAILED, "Missing env profile resource: %s" % profile_path)
	var loaded: AppEnvConfig = ResourceLoader.load(profile_path) as AppEnvConfig
	if loaded == null:
		return Result.err_code(_ERR_LOAD_FAILED, "Invalid AppEnvConfig resource: %s" % profile_path)
	return Result.ok(loaded)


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


## 注册 ShieldRuntime 默认验签与挂载钩子并向 App.patch 下发强类型热更配置。
func _apply_patch_config(env_cfg: AppEnvConfig) -> Result:
	if App.patch == null:
		return Result.ok()
	App.patch.set_default_hooks(
		_mount_verified_pack,
		ShieldRuntime.verify_manifest_signature
	)
	return App.patch.configure(env_cfg.to_patch_config(App.env.get_platform_name()))


## 适配 PatchConfig 两参数挂载回调至 ShieldRuntime 单参数验签挂载接口。
static func _mount_verified_pack(pack_path: String, _entry: PatchPackEntry) -> bool:
	return ShieldRuntime.mount_verified_patch(pack_path)
#endregion
