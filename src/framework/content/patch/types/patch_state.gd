class_name PatchState
extends RefCounted

## 热更新系统状态机枚举、执行结果枚举与标准错误码契约。

#region State & Outcome Enums
## 热更新状态机生命周期阶段枚举。
enum Value {
	IDLE = 0,                  ## 空闲待命，可接受启动检更或按需拉取请求
	CHECKING_MANIFEST = 1,     ## 正在拉取并验签远端清单与签名文件
	UP_TO_DATE = 2,            ## 本地版本已是最新或已安全跳过更新
	FORCE_UPDATE_REQUIRED = 3, ## 客户端构建号低于远端强更基线，须整包升级
	PLAN_READY = 4,            ## 已完成差异计算与磁盘空间预检，等待执行更新
	DOWNLOADING = 5,           ## 正在执行并发断点续传下载
	VERIFYING = 6,             ## 正在核验暂存分包哈希、签名并晋升至生效目录
	APPLYING_HOT_MOUNT = 7,    ## 正在进程内按依赖拓扑依次热挂载玩法分包
	COMMITTING_RESTART = 8,    ## 正在原子提交新清单以供重启冷启预挂载
	RESTART_REQUIRED = 9,      ## 新清单已落盘，须退出并重新进入游戏以生效
	DONE = 10,                 ## 本次热更新或按需准备事务已成功完成
	FAILED = 11,               ## 本次热更新事务因错误中止
}

## 单次应用计划或按需加载的最终生效结果分类。
enum ApplyOutcome {
	NO_CHANGES = 0,            ## 无需下载与挂载，当前已就绪
	APPLIED_HOT = 1,           ## 已在当前进程热挂载生效，无需重启
	RESTART_REQUIRED = 2,      ## 已原子落盘并切清单，须重启后由底层预挂载生效
	FORCE_UPDATE_REQUIRED = 3, ## 命中强更基线，禁止热更
	OFFLINE_FALLBACK = 4,      ## 检更断网时按配置回退使用本地版本
}
#endregion


#region Error Codes
const ERR_NOT_CONFIGURED: String = "Patch.NotConfigured"                 ## 缺少必填热更新配置项
const ERR_BUSY: String = "Patch.Busy"                                    ## 状态机忙碌，拒绝冲突操作
const ERR_CANCELLED: String = "Patch.Cancelled"                          ## 异步热更新任务已被外部取消
const ERR_MANIFEST_FETCH: String = "Patch.ManifestFetchFailed"           ## 所有镜像源拉取远端清单均失败
const ERR_MANIFEST_SIGNATURE: String = "Patch.ManifestSignatureInvalid"  ## 远端清单签名缺失或验签未通过
const ERR_MANIFEST_SCHEMA: String = "Patch.ManifestSchemaInvalid"        ## 远端清单 JSON 结构或字段非法
const ERR_BUILD_MISMATCH: String = "Patch.BuildMismatch"                 ## 清单目标构建号与当前客户端不一致
const ERR_ROLLBACK_BLOCKED: String = "Patch.RollbackBlocked"             ## 远端序列号低于本地高水位，拦截降级重放
const ERR_FORCE_UPDATE: String = "Patch.ForceUpdateRequired"             ## 命中强更基线，必须升级整包
const ERR_DISK_SPACE: String = "Patch.InsufficientDiskSpace"             ## 本地可用磁盘空间不足
const ERR_DOWNLOAD_FAILED: String = "Patch.DownloadFailed"               ## 分包下载经全部重试与镜像切流仍失败
const ERR_HASH_MISMATCH: String = "Patch.HashMismatch"                   ## 下载分包字节大小或 SHA-256 摘要不匹配
const ERR_PACK_SIGNATURE: String = "Patch.PackSignatureInvalid"          ## 下载分包头部签名校验未通过
const ERR_DEP_MISSING: String = "Patch.DependencyMissing"                ## 清单中缺失目标模块或其前置依赖分包
const ERR_DEP_CYCLE: String = "Patch.DependencyCycle"                    ## 分包依赖图存在循环引用
const ERR_MOUNT_FAILED: String = "Patch.MountFailed"                     ## 底层挂载器挂载分包失败
const ERR_STORE_IO: String = "Patch.StoreIOFailed"                       ## 本地补丁沙盒目录或文件读写失败
#endregion


## 将状态机枚举转换为可读大写名称。
static func to_state_name(state: Value) -> String:
	match state:
		Value.IDLE:
			return "IDLE"
		Value.CHECKING_MANIFEST:
			return "CHECKING_MANIFEST"
		Value.UP_TO_DATE:
			return "UP_TO_DATE"
		Value.FORCE_UPDATE_REQUIRED:
			return "FORCE_UPDATE_REQUIRED"
		Value.PLAN_READY:
			return "PLAN_READY"
		Value.DOWNLOADING:
			return "DOWNLOADING"
		Value.VERIFYING:
			return "VERIFYING"
		Value.APPLYING_HOT_MOUNT:
			return "APPLYING_HOT_MOUNT"
		Value.COMMITTING_RESTART:
			return "COMMITTING_RESTART"
		Value.RESTART_REQUIRED:
			return "RESTART_REQUIRED"
		Value.DONE:
			return "DONE"
		Value.FAILED:
			return "FAILED"
		_:
			return "UNKNOWN"
