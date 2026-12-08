class_name PatchConfig
extends RefCounted

## 热更新运行时配置、网络容灾参数与外部底层适配器回调契约。

#region Identity & Manifest Sources
## 是否启用热更新检查与下载流程；为 false 时直接跳过检更并放行。
var enabled: bool = false

## 当前客户端引擎与密钥构建指纹标识，用于与远端清单强匹配及隔离本地补丁目录。
var build_id: String = ""

## 当前目标运行平台标识，例如 windows、macos、android、ios，用于核验清单归属平台。
var platform: String = ""

## 本地热更补丁沙盒根目录，其下按 build_id 划分 staging、packs 与双清单文件。
var patch_root_dir: String = "user://patches"

## 远端清单基础地址列表，按序作为主镜像与备用镜像故障切换源。
var manifest_urls: PackedStringArray = PackedStringArray()

## 远端清单文件名，与镜像基础地址拼接后作为清单下载路径。
var manifest_filename: String = "manifest.json"

## 远端清单离线签名文件名，与镜像基础地址拼接后用于校验清单原始字节。
var signature_filename: String = "manifest.sig"

## 首包内置初始基线清单路径，尚无热更覆盖时作为本地版本基线。
var base_manifest_path: String = "res://release_manifest.json"

## 内存直传的首包基线清单 JSON 文本，非空时优先于 base_manifest_path，供测试注入。
var base_manifest_json_override: String = ""
#endregion


#region Network, Disk & Watchdog Policies
## 拉取远端清单网络失败时是否允许回退使用本地已生效版本进入游戏。
var allow_offline_fallback: bool = false

## 单批次分包并发下载上限，最小值为 1。
var max_concurrency: int = 2

## 单个镜像源在网络波动或流中断时的最大重试次数，最小值为 1。
var max_retries_per_mirror: int = 2

## 连接、响应头或流式读块期间无字节到达的静默超时阈值，单位毫秒。
var stall_timeout_msec: int = 15000

## 网络重试指数退避的初始等待基数，单位秒。
var retry_base_delay_sec: float = 1.0

## 磁盘空间预检安全冗余字节数，要求可用空间不少于待下总字节加本冗余值。
var min_free_space_margin_bytes: int = 64 * 1024 * 1024

## 连续未确认健康启动的最大容忍次数，达到上限时自动回滚至上一健康清单并拉黑故障序列号。
var max_unconfirmed_boots: int = 2
#endregion


#region Injected Adapter Callbacks
## 远端清单原始字节与签名校验回调，签名为 func(raw_bytes: PackedByteArray, sig_bytes: PackedByteArray) -> bool。
var manifest_verifier_cb: Callable = Callable()

## 单个分包落盘前的头部签名校验回调，签名为 func(pack_path: String, entry: PatchPackEntry) -> bool。
var pack_verifier_cb: Callable = Callable()

## 单个分包热挂载执行回调，签名为 func(pack_path: String, entry: PatchPackEntry) -> Result；未设置时回退引擎 load_resource_pack。
var pack_mounter_cb: Callable = Callable()

## 沙盒目录剩余磁盘字节数查询回调，签名为 func(dir_path: String) -> int；返回负数表示跳过空间预检。
var free_space_provider_cb: Callable = Callable()
#endregion


## 校验配置必填字段合法性并对数值下限执行归一化修正。
func validate() -> Result:
	if not enabled:
		return Result.ok()
	if build_id.strip_edges().is_empty():
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchConfig requires non-empty build_id.")
	if patch_root_dir.strip_edges().is_empty():
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchConfig requires non-empty patch_root_dir.")
	if manifest_urls.is_empty():
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "PatchConfig requires at least one manifest base URL.")
	if max_concurrency < 1:
		max_concurrency = 1
	if max_retries_per_mirror < 1:
		max_retries_per_mirror = 1
	if max_unconfirmed_boots < 1:
		max_unconfirmed_boots = 1
	return Result.ok()
