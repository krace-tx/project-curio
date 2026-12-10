class_name GameManifest
extends BaseAppManifest

## 具体游戏顶层模块装配清单资源。
##
## 定位：归属 src/game/composition，固化为 game_manifest.tres 并绑定至 boot_config.tres，驱动 GameAssembler 执行业务装配。
## 核心流程：冷启 ManifestBootStep 调用 install_async -> 驱动 GameAssembler 完成构造预热 -> 向 App 注册前置逆序停机钩子。
## 依赖边界：组合 BaseAppManifest、BootContext、GameAssembler 与框架门面 App，代码层无任何下层模块反向引用本资源。

#region Static Runtime Owner
## 当前进程唯一激活的业务模块装配器实例，仅在冷启安装期间持有并在停机时清空。
static var _active_assembler: GameAssembler = null
#endregion


#region BaseAppManifest Implementation
## 执行常驻宿主与游戏业务模块装配，并将前置优雅停机协议挂载至 App。
func install_async(ctx: BootContext) -> Result:
	if _active_assembler != null and _active_assembler.is_initialized():
		return Result.ok()

	var assembler := GameAssembler.new()
	var res: Result = await assembler.initialize_async(ctx)
	if res.is_err():
		await assembler.shutdown_async()
		return res

	_active_assembler = assembler
	App.register_upper_shutdown(GameManifest.shutdown_active_async)
	return Result.ok()
#endregion


#region Teardown & Test Isolation
## 获取当前激活的顶层装配器实例，仅用于启动诊断与集成测试断言。
static func get_active_assembler() -> GameAssembler:
	return _active_assembler


## 逆序关闭并清空当前激活的业务装配器实例，由 App 退出流程或测试清理调用。
static func shutdown_active_async() -> void:
	App.unregister_upper_shutdown(GameManifest.shutdown_active_async)
	if _active_assembler == null:
		return
	var target: GameAssembler = _active_assembler
	_active_assembler = null
	await target.shutdown_async()
#endregion
