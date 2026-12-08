class_name AddonVideoAdapter
extends RefCounted

## FFmpeg GDExtension 视频流解码适配器。
##
## 定位：归属 framework/media/video/internal，桥接 addons/ffmpeg 注册的 FFmpegVideoStream 解码现代高清视频格式。
## 核心流程：探测 ClassDB 是否注册 FFmpegVideoStream -> 按扩展名过滤 -> 优先经 ResourceLoader 加载或反射实例化视频流。
## 依赖边界：仅依赖 VideoPlayer 错误码常量、Result 与引擎 ClassDB。

## FFmpeg GDExtension 视频流类名。
const EXTENSION_CLASS: StringName = &"FFmpegVideoStream"
## 支持解码的视频文件扩展名集合。
const SUPPORTED_EXTENSIONS: Array[String] = [
	"mp4", "m4v", "mkv", "avi", "mov", "webm", "flv", "wmv", "ts"
]


## 初始化适配器钩子。
func setup() -> void:
	pass


## 销毁适配器钩子。
func dispose() -> void:
	pass


## 查询当前运行环境是否已加载 FFmpegVideoStream 扩展类。
func is_available() -> bool:
	return ClassDB.class_exists(EXTENSION_CLASS)


## 返回当前适配器可读名称。
func get_adapter_name() -> String:
	return "FFmpeg GDExtension" if is_available() else "FFmpeg GDExtension Unavailable"


## 判断当前适配器能否解码指定路径的视频文件。
func can_handle(file_path: String) -> bool:
	return is_available() and file_path.get_extension().to_lower() in SUPPORTED_EXTENSIONS


## 按给定路径创建并返回 VideoStream 实例。
func create_stream(file_path: String) -> Result:
	if ResourceLoader.exists(file_path, "VideoStream"):
		var loaded_res := ResourceLoader.load(file_path, "VideoStream")
		if loaded_res != null and loaded_res is VideoStream:
			return Result.ok(loaded_res as VideoStream)

	if not is_available():
		return Result.err_code(
			VideoPlayer.ERR_ADDON_NOT_INSTALLED,
			"FFmpeg GDExtension plugin is not loaded in ClassDB."
		)

	var stream: Object = ClassDB.instantiate(EXTENSION_CLASS)
	if stream == null or not (stream is VideoStream):
		return Result.err_code(
			VideoPlayer.ERR_INSTANTIATION_FAILED,
			"Failed to instantiate VideoStream from class '%s'." % String(EXTENSION_CLASS)
		)

	stream.set("file", file_path)
	return Result.ok(stream as VideoStream)
