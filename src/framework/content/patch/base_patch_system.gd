@abstract
class_name BasePatchSystem
extends Node

## 分包热更新与按需分包挂载门面契约。[br]
##
## 本抽象基类作为业务层与启动管线访问热更新能力的唯一规范入口，纯无头字节包同步引擎，核心职责：[br]
## - 远端签名清单核验：拉取 [code]manifest.json[/code] 与 [code]manifest.sig[/code]，执行签名校验、平台匹配与高水位防回滚检查；[br]
## - 差异规划与拓扑展开：按启动阶段与按需分包计算最小下载集，自动展开传递依赖并拦截循环依赖与磁盘空间不足；[br]
## - 弱网断点续传与容灾：支持 HTTP Range 206 流式续传、静默超时退避重试，并在哈希或包头验签失败时自动切换备用镜像；[br]
## - 双轨生效分流：底层或已加载分包变更时原子切清单并返回重启信号，未加载按需分包则在当前进程直接热挂载进 VFS；[br]
## - A/B 双清单启动看门狗：连续未确认启动达到阈值时自动回滚至上一健康版本并拉黑故障序列号，支持健康确认清理与按需分包卸载。

## 热更新状态机发生跃迁时触发，[param state] 为目标状态枚举，[param detail] 为阶段诊断字典。
@warning_ignore("unused_signal")
signal state_changed(state: PatchState.Value, detail: Dictionary)

## 分包流式下载推进时触发，上报当前累计已下载字节、本批次总字节与正在传输的分包标识。
@warning_ignore("unused_signal")
signal progress_updated(downloaded_bytes: int, total_bytes: int, current_pack_id: String)


#region Configuration & State Queries
## 注册启动期默认底层挂载、验签与磁盘空间钩子，后续 configure 未显式指定时自动继承。
@abstract
func set_default_hooks(
	pack_mounter_cb: Callable = Callable(),
	manifest_verifier_cb: Callable = Callable(),
	pack_verifier_cb: Callable = Callable(),
	free_space_provider_cb: Callable = Callable()
) -> void


## 清除已注册的启动期默认底层回调钩子。
@abstract
func clear_default_hooks() -> void


## 应用运行时热更新配置、沙盒根目录与底层验签挂载适配器回调。[br]
## [param config] 完整热更新配置实例，不可为空。[br]
## 返回 [Result]：配置合法时返回成功，缺少必填项时返回 [constant PatchState.ERR_NOT_CONFIGURED]。
@abstract
func configure(config: PatchConfig) -> Result


## 获取当前热更新状态机所处状态枚举。
@abstract
func get_state() -> PatchState.Value


## 获取当前本地生效的签名清单；尚无补丁时回退为首包基线清单，未配置时返回空。
@abstract
func get_active_manifest() -> PatchManifest


## 获取最近一次启动检更产出的待执行差异计划快照；已执行完成或尚未检更时返回空。
@abstract
func get_pending_plan() -> PatchPlan
#endregion


#region Boot Update & On-Demand Pack Operations
## 异步执行冷启动检更：拉取远端签名清单并规划启动期必更分包差异集，并发调用自动单飞合并。[br]
## [param token] 可选协作式取消令牌。[br]
## 返回 [Result]：成功时 [member Result.value] 为 [PatchPlan]；失败时携带 [PatchState] 对应错误码。
@abstract
func check_boot_update_async(token: CancellationToken = null) -> Result


## 异步执行当前挂起的启动差异计划，完成断点下载、双重验签、原子提交及热挂载或重启分流，并发调用自动单飞合并。[br]
## [param token] 可选协作式取消令牌。[br]
## 返回 [Result]：成功时 [member Result.value] 为 [PatchApplyReport]；命中强更时返回 [constant PatchState.ERR_FORCE_UPDATE]。
@abstract
func apply_pending_update_async(token: CancellationToken = null) -> Result


## 异步确保指定按需分包及其全部前置依赖分包已下载验签并挂载进 VFS，同分包并发请求自动单飞合并防重入。[br]
## [param pack_id] 目标分包标识，对应清单中的分包 ID。[br]
## [param token] 可选协作式取消令牌。[br]
## 返回 [Result]：成功时 [member Result.value] 为 [PatchApplyReport]；若依赖链涉及底层重启包，结果标记为需要重启。
@abstract
func ensure_pack_ready_async(pack_id: StringName, token: CancellationToken = null) -> Result


## 在后台低并发静默预下载本地已安装但已过期的按需分包，仅下载验签落盘而不提前挂载；
## 若期间业务主动请求同一分包，[method ensure_pack_ready_async] 将自动单飞接管同一条下载任务。[br]
## [param token] 可选协作式取消令牌，取消时保留 [code].part[/code] 断点供下次续传。[br]
## 返回 [Result]：成功时 [member Result.value] 为诊断字典，包含 [code]prefetched_packs[/code]、[code]skipped_packs[/code] 与 [code]restart_required[/code]。
@abstract
func prefetch_installed_packs_async(token: CancellationToken = null) -> Result


## 卸载指定已安装的按需分包，清除安装记录并删除本地未在运行中的沙盒分包文件以回收存储空间。[br]
## [param pack_id] 目标按需分包标识。[br]
## 返回 [Result]：若分包已在当前进程加载则返回 [constant PatchState.ERR_BUSY]。
@abstract
func uninstall_pack(pack_id: StringName) -> Result


## 获取本地沙盒持久化的已安装按需分包标识列表。
@abstract
func get_installed_packs() -> Array[StringName]
#endregion


#region Loaded Pack Tracking & Boot Watchdog
## 登记指定分包已加载至当前进程内存，后续若该分包存在新版将强制转为重启生效以避免半路覆盖。
@abstract
func mark_pack_loaded(pack_id: StringName) -> void


## 查询指定分包在当前进程生命周期内是否已处于加载态。
@abstract
func is_pack_loaded(pack_id: StringName) -> bool


## 冷启动阶段按本地已生效清单预挂载已落盘的启动组与已安装按需分包，保证重启更新立即生效。[br]
## 返回 [Result]：成功时 [member Result.value] 包含 [code]mounted_packs[/code] 与 [code]release_seq[/code]。
@abstract
func mount_active_packs_on_boot() -> Result


## 记录一次冷启动尝试；当未确认启动次数达到配置上限时，自动将生效清单回滚至上一健康版本并拉黑故障序列号。[br]
## 返回 [Result]：成功时 [member Result.value] 包含 [code]rolled_back[/code]、[code]unconfirmed_boots[/code] 与 [code]blacklisted_seq[/code]。
@abstract
func record_boot_attempt() -> Result


## 在首屏稳定渲染后确认本次启动健康，清零未确认计数、晋升当前清单为健康基线并清理过期分包。[br]
## 返回 [Result]：成功时 [member Result.value] 包含本次回收的陈旧分包数量 [code]pruned_count[/code]。
@abstract
func confirm_boot_healthy() -> Result


## 获取当前状态、生效序列号、已挂载分包、已加载分包与看门狗状态的只读诊断快照字典。
@abstract
func get_diagnostics() -> Dictionary
#endregion
