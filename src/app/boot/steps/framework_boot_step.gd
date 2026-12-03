class_name FrameworkBootStep
extends BaseBootStep

## 框架内核装配与原生扩展完整性核验步骤。
##
## 定位：冷启动流水线首步，驱动 App.bootstrap() 安装全部 17 个框架子系统并按需核验 C++ 原生扩展指纹。
## 核心流程：执行 App.bootstrap -> 按 BootConfig 开关执行 NativeExtGuard 二进制摘要核验。
## 依赖边界：归属 src/app/boot/steps，仅依赖 App、NativeExtGuard 与本层契约。

#region Constants
## 本步骤唯一标识。
const STEP_ID: StringName = &"framework"
#endregion


#region BaseBootStep Contract
## 返回框架装配步骤标识。
func get_step_id() -> StringName:
	return STEP_ID


## 异步执行内核装配并在配置开启时执行原生扩展摘要校验。
func execute_async(ctx: BootContext) -> Result:
	var boot_res: Result = await App.bootstrap()
	if boot_res.is_err():
		return boot_res
	if ctx.boot_config != null and ctx.boot_config.verify_native_ext:
		return NativeExtGuard.verify_binary_integrity()
	return Result.ok()
#endregion
