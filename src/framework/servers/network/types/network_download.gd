class_name NetworkDownload
extends RefCounted

## 文件下载任务配置对象。[br]
##
## [b]核心职责：[/b][br]
## 1. 统一承载常规原子下载与 HTTP Range 206 流式断点续传的路径、摘要校验与超时参数；[br]
## 2. 通过配置对象收敛下载回调与取消令牌，避免传输接口参数爆炸。

#region Download Fields
## 目标下载完整 URL 或相对路径。
var url: String = ""

## 本地落盘路径；普通模式为最终目标路径，续传模式为 .part 断点暂存路径。
var save_path: String = ""

## 是否启用 HTTP Range 206 流式断点续传；为 true 时断流、超时或取消均保留残片。
var resumable: bool = false

## 预期完整文件字节数，用于续传进度回调分母计算，未知时为 0。
var expected_total_bytes: int = 0

## 可选预期 32 位十六进制 MD5 摘要，非空时在落盘前执行强校验。
var expected_md5: String = ""

## 可选预期 64 位十六进制 SHA-256 摘要，非空时在落盘前执行强校验。
var expected_sha256: String = ""

## 单次下载附加的自定义请求头列表。
var headers: PackedStringArray = PackedStringArray()

## 是否自动注入全局默认请求头与业务 Bearer Token；普通下载默认开启，CDN 续传默认关闭。
var include_auth: bool = true

## 流式续传期间无字节到达的静默超时阈值，单位毫秒。
var stall_timeout_msec: int = 15000

## 下载进度回调函数，签名为 func(downloaded_bytes: int, total_bytes: int)。
var on_progress: Callable = Callable()

## 可选协作式取消令牌。
var cancel_token: CancellationToken = null
#endregion


#region Factories & Fluent Builders
## 构造常规事务级原子下载任务，默认携带全局业务鉴权头。
static func to_file(p_url: String, p_save_path: String) -> NetworkDownload:
	var task: NetworkDownload = NetworkDownload.new()
	task.url = p_url.strip_edges()
	task.save_path = p_save_path.strip_edges()
	task.resumable = false
	task.include_auth = true
	return task


## 构造支持 HTTP Range 206 追加续写的流式下载任务，默认直连公共 CDN 不附带业务鉴权头。
static func resumable_to_part(
	p_url: String,
	p_part_path: String,
	p_expected_total_bytes: int = 0
) -> NetworkDownload:
	var task: NetworkDownload = NetworkDownload.new()
	task.url = p_url.strip_edges()
	task.save_path = p_part_path.strip_edges()
	task.resumable = true
	task.expected_total_bytes = maxi(0, p_expected_total_bytes)
	task.include_auth = false
	return task


## 链式设置预期 MD5 完整性校验码。
func with_md5(p_md5: String) -> NetworkDownload:
	expected_md5 = p_md5.strip_edges().to_lower()
	return self


## 链式设置预期 SHA-256 完整性校验码。
func with_sha256(p_sha256: String) -> NetworkDownload:
	expected_sha256 = p_sha256.strip_edges().to_lower()
	return self


## 链式设置自定义请求头列表。
func with_headers(p_headers: PackedStringArray) -> NetworkDownload:
	headers = p_headers.duplicate()
	return self


## 链式控制是否自动附带全局业务鉴权头。
func with_auth(p_include_auth: bool) -> NetworkDownload:
	include_auth = p_include_auth
	return self


## 链式设置续传流静默超时阈值，单位毫秒。
func with_stall_timeout(p_timeout_msec: int) -> NetworkDownload:
	stall_timeout_msec = maxi(0, p_timeout_msec)
	return self


## 链式设置下载进度回调。
func with_progress(p_on_progress: Callable) -> NetworkDownload:
	on_progress = p_on_progress
	return self


## 链式绑定协作式取消令牌。
func with_cancel(p_token: CancellationToken) -> NetworkDownload:
	cancel_token = p_token
	return self
#endregion
