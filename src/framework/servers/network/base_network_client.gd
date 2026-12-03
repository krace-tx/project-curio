@abstract
class_name BaseNetworkClient
extends Node

## 网络通信客户端契约。[br]
##
## 本抽象基类作为全框架访问 HTTP 请求、原始字节拉取与文件传输的唯一规范入口，核心职责：[br]
## - 有界并发请求调度：基于并发上限与等待队列管理连接池，支持自动复用与退避重试；[br]
## - 统一鉴权与 401 单飞刷新：管理全局基础地址、公共头、Bearer Token、HMAC 签名与 401 透明续期；[br]
## - 对称配置驱动传输：以 [NetworkRequest]、[NetworkDownload] 与 [NetworkUpload] 统一描述所有异步传输；[br]
## - 异步取消与优雅停机：全链路支持 [CancellationToken]，退出时通过 [method cancel_all] 统一中止飞行任务。[br]
##
## 业务代码应统一通过 [code]App.net[/code] 访问本契约提供的方法。


#region Configuration & Authentication
## 设置全局 API 基础地址；传入相对路径时自动拼接该前缀，传入完整 URL 时忽略。
@abstract
func set_base_url(base_url: String) -> void


## 获取当前配置的全局 API 基础地址。
@abstract
func get_base_url() -> String


## 查询当前是否已配置非空的全局 API 基础地址。
@abstract
func has_base_url() -> bool


## 设置全局会话鉴权令牌，后续启用鉴权的请求自动附带 Authorization Bearer 头。
@abstract
func set_auth_token(token: String) -> void


## 获取当前已设置的会话鉴权令牌，未设置时返回空字符串。
@abstract
func get_auth_token() -> String


## 清除当前全局会话鉴权令牌。
@abstract
func clear_auth_token() -> void


## 设置全局默认请求头；传入空值时移除对应键。
@abstract
func set_default_header(key: String, value: String) -> void


## 移除指定的全局默认请求头。
@abstract
func remove_default_header(key: String) -> void


## 清空全部全局默认请求头，不影响鉴权令牌。
@abstract
func clear_default_headers() -> void


## 配置全局 HTTP 请求防篡改 HMAC-SHA256 签名密钥与可选毫秒时间戳提供器。
@abstract
func set_request_signing(secret: String, timestamp_ms_getter: Callable = Callable()) -> void


## 清除全局 HTTP 请求防篡改签名配置。
@abstract
func clear_request_signing() -> void


## 注册 HTTP 401 鉴权失效自动刷新处理器，触发单飞续期并透明重放原请求一次。
@abstract
func set_unauthorized_handler(handler: Callable) -> void


## 清除已注册的 HTTP 401 自动刷新处理器。
@abstract
func clear_unauthorized_handler() -> void
#endregion


#region HTTP Requests
## 发送通用配置化异步 HTTP 请求，支持完整自定义方法、超时、重试、签名与取消令牌。[br]
## [param request] 封装了完整请求参数的 [NetworkRequest] 实例。[br]
## 返回 [Result]：成功时 [member Result.value] 为解析后的 JSON 或原始文本。
@abstract
func request_async(request: NetworkRequest) -> Result


## 发起异步 HTTP GET 请求并自动编码查询参数。[br]
## [param url] 请求目标完整 URL 或相对路径。[br]
## [param params] URL 查询参数字典。[br]
## [param custom_headers] 单次请求附加的自定义头。[br]
## [param cancel_token] 协作式取消令牌。
@abstract
func http_get_async(
	url: String,
	params: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result


## 发起异步 HTTP POST 请求，请求体自动序列化为 JSON。[br]
## [param url] 请求目标完整 URL 或相对路径。[br]
## [param body] 请求体字典。[br]
## [param custom_headers] 单次请求附加的自定义头。[br]
## [param cancel_token] 协作式取消令牌。
@abstract
func http_post_async(
	url: String,
	body: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result


## 发起异步 HTTP PUT 请求，请求体自动序列化为 JSON。[br]
## [param url] 请求目标完整 URL 或相对路径。[br]
## [param body] 请求体字典。[br]
## [param custom_headers] 单次请求附加的自定义头。[br]
## [param cancel_token] 协作式取消令牌。
@abstract
func http_put_async(
	url: String,
	body: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result


## 发起异步 HTTP DELETE 请求并自动编码查询参数。[br]
## [param url] 请求目标完整 URL 或相对路径。[br]
## [param params] URL 查询参数字典。[br]
## [param custom_headers] 单次请求附加的自定义头。[br]
## [param cancel_token] 协作式取消令牌。
@abstract
func http_delete_async(
	url: String,
	params: Dictionary = {},
	custom_headers: PackedStringArray = [],
	cancel_token: CancellationToken = null
) -> Result


## 异步拉取远端原始二进制字节流，不做 JSON 解析；默认不附带业务鉴权头，适用于 CDN 静态文件与签名核验。[br]
## [param url] 远端资源完整 URL 或相对路径。[br]
## [param stall_timeout_msec] 无字节到达静默超时阈值，单位毫秒。[br]
## [param custom_headers] 单次请求附加的自定义头。[br]
## [param include_auth] 是否自动注入全局默认头与业务 Bearer Token。[br]
## [param cancel_token] 协作式取消令牌。[br]
## 返回 [Result]：成功时 [member Result.value] 为 [PackedByteArray]。
@abstract
func http_bytes_async(
	url: String,
	stall_timeout_msec: int = 15000,
	custom_headers: PackedStringArray = [],
	include_auth: bool = false,
	cancel_token: CancellationToken = null
) -> Result
#endregion


#region File Transfer
## 异步执行文件下载任务，按 [NetworkDownload] 配置自动路由至常规原子落盘或 HTTP Range 206 断点续传。[br]
## [param task] 由 [method NetworkDownload.to_file] 或 [method NetworkDownload.resumable_to_part] 构建的下载任务。[br]
## 返回 [Result]：成功时 [member Result.value] 为落盘路径。
@abstract
func download_async(task: NetworkDownload) -> Result


## 异步执行二进制文件上传任务，按 [NetworkUpload] 封装 multipart/form-data 提交。[br]
## [param task] 由 [method NetworkUpload.multipart] 构建的上传任务。[br]
## 返回 [Result]：成功时 [member Result.value] 为响应体解析结果。
@abstract
func upload_async(task: NetworkUpload) -> Result
#endregion


#region Lifecycle & Diagnostics
## 立即中止当前所有排队中与飞行中的 API 请求、文件上传、常规下载及断点续传任务。
@abstract
func cancel_all(reason: String = "All network transfers cancelled.") -> void


## 获取网络客户端与连接池的运行时只读诊断指标快照。
@abstract
func get_diagnostics() -> Dictionary
#endregion
