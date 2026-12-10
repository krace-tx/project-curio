class_name ManifestBootStep
extends BaseBootStep

## 顶层模块装配清单校验与执行步骤。
##
## 定位：在底座内核、环境预设与本地补丁预挂载就绪后，驱动 BootConfig 绑定的 BaseAppManifest 完成上层业务服务与路由装配。
## 核心流程：校验 BootConfig.validate_manifest -> 若配置了清单则调用 install_async -> 记录装配日志。
## 依赖边界：归属 src/game/bootstrap/steps，仅依赖 BaseBootStep、BaseAppManifest、BootConfig、BootContext 与框架门面 App。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"manifest"

## 模块清单冷启步骤日志标签。
const _LOG_TAG: String = "BootManifest"

## 上下文缺少有效 BootConfig 时的错误码。
const _ERR_MISSING_CONFIG: String = "Boot.MissingConfig"
#endregion


#region BaseBootStep Contract
## 返回模块装配清单步骤唯一标识。
func get_step_id() -> StringName:
	return STEP_ID


## 校验并执行绑定的顶层模块装配清单，失败时熔断冷启动流水线。
func execute_async(ctx: BootContext) -> Result:
	if ctx == null or ctx.boot_config == null:
		return Result.err_code(_ERR_MISSING_CONFIG, "BootContext.boot_config is null during manifest step.")

	var cfg_check: Result = ctx.boot_config.validate_manifest()
	if cfg_check.is_err():
		return cfg_check

	var manifest: BaseAppManifest = ctx.boot_config.app_manifest
	if manifest == null:
		if App.logger != null:
			App.logger.info(_LOG_TAG, "No app_manifest configured and require_manifest=false; skipped.")
		return Result.ok()

	var install_res: Result = await manifest.install_async(ctx)
	if install_res.is_err():
		return install_res

	if App.logger != null:
		App.logger.info(_LOG_TAG, "App manifest installed successfully.")
	return Result.ok()
#endregion
