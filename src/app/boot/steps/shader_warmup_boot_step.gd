class_name ShaderWarmupBootStep
extends BaseBootStep

## 启动期公共常驻着色器分帧预热步骤。
##
## 定位：依据 BootConfig.boot_shader_config 注册并激活 BaseShaderSystem.SCOPE_BOOT 作用域，消除首屏着色器卡顿。
## 核心流程：校验有效预热路径 -> register_scope -> acquire_scope 分帧烘烤，无配置时零开销短路。
## 依赖边界：归属 src/app/boot/steps，声明为非关键步骤，预热失败仅告警降级不阻断进场。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"shader_warmup"
#endregion


#region BaseBootStep Contract
## 返回着色器预热步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 着色器预热失败允许告警降级放行，不阻断玩家进入游戏。
func is_critical() -> bool:
	return false


## 若配置了有效公共着色器清单则分帧激活启动常驻作用域。
func execute_async(ctx: BootContext) -> Result:
	if App.shader == null or ctx.boot_config == null or ctx.boot_config.boot_shader_config == null:
		return Result.ok()
	var shader_cfg: ShaderWarmupConfig = ctx.boot_config.boot_shader_config
	if shader_cfg.get_valid_paths().is_empty():
		return Result.ok()
	var reg_res: Result = App.shader.register_scope(BaseShaderSystem.SCOPE_BOOT, shader_cfg)
	if reg_res.is_err():
		return reg_res
	return await App.shader.acquire_scope(BaseShaderSystem.SCOPE_BOOT, Callable(), ctx.cancel_token)
#endregion
