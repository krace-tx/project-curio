class_name EngineVideoAdapter
extends RefCounted

## 引擎内置原生软解视频流保底适配器。
##
## 定位：归属 framework/media/video/internal，在未安装外部编解码扩展时提供零依赖的 Ogg Theora 视频流创建保底。
## 核心流程：校验 .ogv 或 .ogg 扩展名 -> 检查 VideoStreamTheora 类可用性 -> 实例化并绑定文件路径。
## 依赖边界：仅依赖 VideoPlayer 错误码常量、Result 与引擎原生 VideoStreamTheora。

## 引擎内置 Theora 视频流类名。
const THEORA_CLASS: StringName = &"VideoStreamTheora"
## 支持软解的视频扩展名集合。
const SUPPORTED_EXTENSIONS: Array[String] = ["ogv", "ogg"]


## 初始化适配器钩子。
func setup() -> void:
	pass


## 销毁适配器钩子。
func dispose() -> void:
	pass


## 查询当前引擎构建是否包含 VideoStreamTheora。
func is_available() -> bool:
	return ClassDB.class_exists(THEORA_CLASS)


## 返回当前适配器可读名称。
func get_adapter_name() -> String:
	return "Godot Engine Theora"


## 判断当前适配器能否解码指定路径的视频文件。
func can_handle(file_path: String) -> bool:
	return file_path.get_extension().to_lower() in SUPPORTED_EXTENSIONS


## 按给定路径创建并返回 VideoStreamTheora 实例。
func create_stream(file_path: String) -> Result:
	if not can_handle(file_path):
		return Result.err_code(
			VideoPlayer.ERR_CODEC_UNSUPPORTED,
			"Engine native player only supports ogv Theora; received '.%s'." % file_path.get_extension()
		)
	if not is_available():
		return Result.err_code(
			VideoPlayer.ERR_ENGINE_STREAM_MISSING,
			"VideoStreamTheora class is unavailable in this engine build."
		)
	var stream := VideoStreamTheora.new()
	stream.file = file_path
	return Result.ok(stream)
