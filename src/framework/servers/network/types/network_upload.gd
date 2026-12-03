class_name NetworkUpload
extends RefCounted

## 二进制文件上传任务配置对象，采用 multipart/form-data 封装。

#region Upload Fields
## 上传目标完整 URL 或相对路径。
var url: String = ""

## multipart 表单文件字段名称。
var field_name: String = "file"

## 待上传的原始二进制字节流。
var file_bytes: PackedByteArray = PackedByteArray()

## 上传表单携带的文件名。
var filename: String = "upload.bin"

## 上传文件的 MIME 类型。
var mime_type: String = "application/octet-stream"

## 单次上传附加的自定义请求头列表。
var headers: PackedStringArray = PackedStringArray()

## 上传总超时上限，单位秒。
var timeout_sec: float = 15.0

## 可选协作式取消令牌。
var cancel_token: CancellationToken = null
#endregion


#region Factories & Fluent Builders
## 构造标准 multipart/form-data 文件上传任务。
static func multipart(
	p_url: String,
	p_field_name: String,
	p_file_bytes: PackedByteArray,
	p_filename: String = "upload.bin"
) -> NetworkUpload:
	var task: NetworkUpload = NetworkUpload.new()
	task.url = p_url.strip_edges()
	task.field_name = p_field_name.strip_edges()
	task.file_bytes = p_file_bytes
	task.filename = p_filename.strip_edges()
	return task


## 链式设置文件 MIME 类型。
func with_mime(p_mime_type: String) -> NetworkUpload:
	mime_type = p_mime_type.strip_edges()
	return self


## 链式设置自定义请求头列表。
func with_headers(p_headers: PackedStringArray) -> NetworkUpload:
	headers = p_headers.duplicate()
	return self


## 链式设置上传超时上限，单位秒。
func with_timeout(p_timeout_sec: float) -> NetworkUpload:
	timeout_sec = maxf(0.0, p_timeout_sec)
	return self


## 链式绑定协作式取消令牌。
func with_cancel(p_token: CancellationToken) -> NetworkUpload:
	cancel_token = p_token
	return self
#endregion
