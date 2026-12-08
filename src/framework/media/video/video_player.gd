class_name VideoPlayer
extends Node

## 视频播控、离屏首帧门控与音画避让公开门面服务。
##
## 定位：归属 framework/media/video，提供与业务界面零耦合的视频播控、静音首帧挂起、过场等待协程与背景音乐正交避让。
## 核心流程：prewarm 或 open 解析可用解码适配器并挂载至 VideoStreamHost -> 首帧就绪揭幕绑定画布 -> 停播恢复背景音乐并按需清理实体化缓存。
## 依赖边界：仅依赖 VideoPlayOptions、VideoStreamHost、VideoCacheManager、AddonVideoAdapter、EngineVideoAdapter、AudioSystem、SandboxFS、BaseFrameworkLogger 与 Result。

#region Signals
## 视频资源成功装载就绪时触发。
@warning_ignore("unused_signal")
signal opened(file_path: String, duration: float)
## 播放器生命周期状态发生迁移时触发。
@warning_ignore("unused_signal")
signal state_changed(new_state: int, old_state: int)
## 视频自然播放结束时触发。
@warning_ignore("unused_signal")
signal playback_finished()
## 当前视频流解码出第一帧有效画面并完成锁存时触发。
@warning_ignore("unused_signal")
signal first_frame_ready()
## 首帧静音挂起预热完成时触发。
@warning_ignore("unused_signal")
signal prewarm_completed(file_path: String, success: bool)
## 打开或播放过程中出现异常时触发。
@warning_ignore("unused_signal")
signal error_occurred(error_code: String, message: String)
#endregion

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"video"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = [&"audio", &"logger"]
#endregion

#region Enums & Error Codes
## 播放器运行状态枚举。
enum State {
	IDLE = 0,
	OPENING = 1,
	PLAYING = 2,
	PAUSED = 3,
	STOPPED = 4,
	FINISHED = 5,
	ERROR = 6,
}

## 视频解码后端类型枚举。
enum BackendType {
	AUTO = 0,
	ADDON_FFMPEG = 1,
	ENGINE_THEORA = 2,
}

## 视频文件路径为空。
const ERR_EMPTY_PATH: String = "Video.EmptyPath"
## 指定路径视频资源不存在。
const ERR_FILE_NOT_FOUND: String = "Video.FileNotFound"
## 视频编码或容器格式不受支持。
const ERR_CODEC_UNSUPPORTED: String = "Video.CodecUnsupported"
## 无可用解码适配器匹配当前视频格式。
const ERR_NO_COMPATIBLE_ADAPTER: String = "Video.NoCompatibleAdapter"
## 未安装或未激活 FFmpeg GDExtension 扩展。
const ERR_ADDON_NOT_INSTALLED: String = "Video.AddonNotInstalled"
## 视频流对象反射实例化失败。
const ERR_INSTANTIATION_FAILED: String = "Video.InstantiationFailed"
## 引擎内置 VideoStreamTheora 类缺失。
const ERR_ENGINE_STREAM_MISSING: String = "Video.EngineStreamMissing"
## 通用播放异常错误码。
const ERR_PLAYBACK_FAILED: String = "Video.PlaybackFailed"
#endregion

#region Dependencies & State
var _audio_system: AudioSystem = null
var _logger: BaseFrameworkLogger = null

var _cache_manager: VideoCacheManager
var _stream_host: VideoStreamHost
var _addon_adapter: AddonVideoAdapter
var _engine_adapter: EngineVideoAdapter
var _active_adapter: RefCounted = null

var _state: int = State.IDLE
var _current_file: String = ""
var _current_options: VideoPlayOptions = null
var _was_bgm_ducked: bool = false
var _operation_token: int = 0
#endregion


#region Lifecycle
func _init(audio_system: AudioSystem = null, logger: BaseFrameworkLogger = null) -> void:
	_audio_system = audio_system
	_logger = logger
	_cache_manager = VideoCacheManager.new()
	_stream_host = VideoStreamHost.new()
	_addon_adapter = AddonVideoAdapter.new()
	_engine_adapter = EngineVideoAdapter.new()


## 初始化离屏流宿主、缓存治理器与解码适配器。
func initialize() -> Result:
	set_process(false)
	_cache_manager.setup()
	_stream_host.setup(self)
	_stream_host.first_frame_ready.connect(first_frame_ready.emit)
	_stream_host.stream_finished.connect(_on_stream_finished)
	_addon_adapter.setup()
	_engine_adapter.setup()
	_set_state(State.IDLE)
	_log_info("Video player initialized. Backends -> [FFmpeg: %s, Engine: %s]" % [
		_addon_adapter.get_adapter_name(), _engine_adapter.get_adapter_name()
	])
	return Result.ok()


func _process(_delta: float) -> void:
	if not _stream_host.poll_frame():
		set_process(false)


## 停止播放并销毁离屏流宿主与缓存状态。
func dispose() -> void:
	_operation_token += 1
	set_process(false)
	stop()
	_stream_host.dispose()
	_cache_manager.dispose()
	_addon_adapter.dispose()
	_engine_adapter.dispose()
	_set_state(State.IDLE)
	_active_adapter = null
	_current_file = ""
	_current_options = null
	if is_inside_tree():
		queue_free()


## 注入音频系统依赖。
func set_audio_system(audio_system: AudioSystem) -> void:
	_audio_system = audio_system


## 注入日志服务依赖。
func set_logger(logger: BaseFrameworkLogger) -> void:
	_logger = logger
#endregion


#region Public Playback Facade
## 在空闲态预创建视频流并进入静音首帧挂起状态，实现正式起播零延迟切换。
func prewarm(file_path: String, standby_first_frame: bool = true) -> Result:
	var clean_path := file_path.strip_edges().replace("\\", "/")
	if clean_path.is_empty():
		var err_msg := "Video file path cannot be empty."
		_emit_error(ERR_EMPTY_PATH, err_msg)
		return Result.err_code(ERR_EMPTY_PATH, err_msg)
	if not _path_exists_or_uri(clean_path):
		var err_msg := "Video file not found at path: %s" % clean_path
		_emit_error(ERR_FILE_NOT_FOUND, err_msg)
		return Result.err_code(ERR_FILE_NOT_FOUND, err_msg)

	if standby_first_frame and not _is_active_state(_state):
		var adapter_res := _resolve_stream_adapter(clean_path)
		if adapter_res.is_ok():
			var adapter: RefCounted = adapter_res.value
			var stream_res: Result = adapter.call("create_stream", _resolve_stream_path(clean_path))
			if stream_res.is_ok() and _stream_host.enter_standby(clean_path, stream_res.value as VideoStream):
				set_process(true)

	prewarm_completed.emit(clean_path, true)
	return Result.ok()


## 打开并挂载指定路径的视频流，按配置自动起播或停留在就绪态。
func open(file_path: String, options: VideoPlayOptions = null) -> Result:
	var clean_path := file_path.strip_edges().replace("\\", "/")
	if clean_path.is_empty():
		var err_msg := "Video file path cannot be empty."
		_emit_error(ERR_EMPTY_PATH, err_msg)
		return Result.err_code(ERR_EMPTY_PATH, err_msg)
	if not _path_exists_or_uri(clean_path):
		var err_msg := "Video file not found at path: %s" % clean_path
		_emit_error(ERR_FILE_NOT_FOUND, err_msg)
		return Result.err_code(ERR_FILE_NOT_FOUND, err_msg)

	_operation_token += 1
	if _active_adapter != null and (_state == State.PLAYING or _state == State.PAUSED):
		stop()
	elif _current_file != "" and _current_file != clean_path:
		_cleanup_ephemeral_cache_if_needed()

	_set_state(State.OPENING)
	_current_options = options if options != null else VideoPlayOptions.new()

	var resolve_res := _resolve_stream_adapter(clean_path)
	if resolve_res.is_err():
		_stream_host.cancel_standby(true)
		_emit_error(resolve_res.error_code(), resolve_res.error_message())
		_set_state(State.ERROR)
		return resolve_res

	_active_adapter = resolve_res.value as RefCounted
	var reuse_standby := _stream_host.is_standby_for(clean_path)
	if reuse_standby:
		_stream_host.consume_standby()
	else:
		var stream_res: Result = _active_adapter.call("create_stream", _resolve_stream_path(clean_path))
		if stream_res.is_err():
			_emit_error(stream_res.error_code(), stream_res.error_message())
			_set_state(State.ERROR)
			return stream_res
		_stream_host.mount_stream(stream_res.value as VideoStream)

	_current_file = clean_path
	_stream_host.apply_options(_current_options)
	_log_info("Opened video '%s' via %s -> Duration=%.2fs StandbyHit=%s" % [
		clean_path.get_file(), get_active_adapter_name(), get_duration(), str(reuse_standby)
	])
	opened.emit(clean_path, get_duration())

	if _current_options.auto_play:
		play()
	else:
		_stream_host.pause()
		_set_state(State.STOPPED)
	return Result.ok()


## 播放剧情过场视频并挂起等待自然播完或外部调用 stop 跳过。
func play_cutscene(
	file_path: String,
	options: VideoPlayOptions = null,
	target: TextureRect = null
) -> Result:
	var clean_path := file_path.strip_edges().replace("\\", "/")
	var opts := options if options != null else VideoPlayOptions.new()
	opts.auto_play = true

	if not _path_exists_or_uri(clean_path):
		var missing_msg := "Video file not found at path: %s" % clean_path
		_emit_error(ERR_FILE_NOT_FOUND, missing_msg)
		_set_state(State.ERROR)
		return Result.err_code(ERR_FILE_NOT_FOUND, missing_msg)

	if target != null and is_instance_valid(target):
		_stream_host.bind_display(target, opts.wait_first_frame)

	var cutscene_state := {"is_done": false}
	var on_finish := func() -> void:
		cutscene_state["is_done"] = true
	playback_finished.connect(on_finish, CONNECT_ONE_SHOT)

	var open_res := open(clean_path, opts)
	if open_res.is_err():
		if playback_finished.is_connected(on_finish):
			playback_finished.disconnect(on_finish)
		if target != null:
			_stream_host.unbind_display(target)
		return open_res

	var token := _operation_token
	var started_msec := Time.get_ticks_msec()
	var gate_timeout := maxf(0.0, opts.first_frame_timeout_seconds)
	var gate_revealed := not opts.wait_first_frame
	if gate_revealed:
		_stream_host.reveal_bound_display()

	while not bool(cutscene_state["is_done"]) and token == _operation_token and is_inside_tree():
		if not gate_revealed and not _stream_host.is_first_frame_ready():
			if float(Time.get_ticks_msec() - started_msec) / 1000.0 >= gate_timeout:
				gate_revealed = true
				_stream_host.reveal_bound_display()
		await get_tree().process_frame

	if playback_finished.is_connected(on_finish):
		playback_finished.disconnect(on_finish)
	if target != null:
		_stream_host.unbind_display(target)
	return Result.ok()


## 绑定业务层 TextureRect 画布节点用于呈现解码帧纹理。
func bind_display(target: TextureRect, hide_until_first_frame: bool = true) -> void:
	_stream_host.bind_display(target, hide_until_first_frame)


## 解除业务层 TextureRect 画布节点绑定。
func unbind_display(target: TextureRect = null) -> void:
	_stream_host.unbind_display(target)


## 启动或继续播放当前挂载的视频流。
func play() -> void:
	if _current_options != null and _current_options.duck_bgm:
		_duck_bgm()
	var needs_poll := _stream_host.play()
	_set_state(State.PLAYING)
	set_process(needs_poll)


## 暂停当前播放中的视频流。
func pause() -> void:
	if _state != State.PLAYING:
		return
	_stream_host.pause()
	_set_state(State.PAUSED)


## 恢复处于暂停态的视频流。
func resume() -> void:
	if _state != State.PAUSED:
		return
	var needs_poll := _stream_host.resume()
	_set_state(State.PLAYING)
	if needs_poll:
		set_process(true)


## 停止当前播放，清空锁存帧纹理并恢复背景音乐音量。
func stop() -> void:
	_operation_token += 1
	set_process(false)
	if _state == State.IDLE:
		_stream_host.stop()
		return
	_stream_host.stop()
	_cache_manager.release_active_path()
	_cleanup_ephemeral_cache_if_needed()
	_restore_bgm()
	_set_state(State.STOPPED)


## 跳转至指定秒数位置。
func seek(seconds: float) -> void:
	_stream_host.seek(seconds)


## 设置当前视频线性音量。
func set_volume(linear_volume: float) -> void:
	var clamped := clampf(linear_volume, 0.0, 1.0)
	_stream_host.set_volume(clamped)
	if _current_options != null:
		_current_options.volume = clamped


## 获取当前视频线性音量。
func get_volume() -> float:
	return _stream_host.get_volume()


## 设置是否循环播放。
func set_looping(loop: bool) -> void:
	_stream_host.set_looping(loop)
	if _current_options != null:
		_current_options.loop = loop


## 查询当前是否处于循环播放模式。
func is_looping() -> bool:
	return _stream_host.is_looping()


## 返回当前播放器状态枚举值。
func get_state() -> int:
	return _state


## 查询当前是否正在播放中。
func is_playing() -> bool:
	return _state == State.PLAYING and _stream_host.is_playing()


## 查询当前是否处于暂停态。
func is_paused() -> bool:
	return _state == State.PAUSED


## 获取当前视频总时长秒数。
func get_duration() -> float:
	return _stream_host.get_duration()


## 获取当前播放进度秒数。
func get_playback_position() -> float:
	return _stream_host.get_playback_position()


## 获取当前锁存的有效视频帧纹理。
func get_video_texture() -> Texture2D:
	var allow_expose := _state == State.PLAYING or _state == State.PAUSED or _state == State.FINISHED
	return _stream_host.get_latched_texture(allow_expose)


## 获取当前加载的视频路径。
func get_current_file() -> String:
	return _current_file


## 获取当前活跃解码适配器名称。
func get_active_adapter_name() -> String:
	return str(_active_adapter.call("get_adapter_name")) if _active_adapter != null else "None"


## 获取当前活跃解码后端枚举类型。
func get_backend_type() -> int:
	if _active_adapter == _addon_adapter:
		return BackendType.ADDON_FFMPEG
	if _active_adapter == _engine_adapter:
		return BackendType.ENGINE_THEORA
	return BackendType.AUTO


## 查询当前视频首帧有效纹理是否已锁存就绪。
func is_first_frame_ready() -> bool:
	return _stream_host.is_first_frame_ready()


## 查询指定路径视频当前是否处于首帧静音挂起态。
func is_prewarmed(file_path: String) -> bool:
	return _stream_host.is_standby_for(file_path.strip_edges().replace("\\", "/"))


## 清理沙盒实体化视频缓存目录。
func clear_cache() -> Result:
	var active := _is_active_state(_state)
	if not active:
		_stream_host.cancel_standby(true)
	return _cache_manager.clear_cache(active)


## 获取沙盒实体化视频缓存占用的总字节数。
func get_cache_size_bytes() -> int:
	return _cache_manager.get_cache_size_bytes()
#endregion


#region Internal Helpers
static func _is_active_state(st: int) -> bool:
	return st == State.OPENING or st == State.PLAYING or st == State.PAUSED


func _resolve_stream_adapter(clean_path: String) -> Result:
	if _addon_adapter.can_handle(clean_path):
		return Result.ok(_addon_adapter)
	if _engine_adapter.can_handle(clean_path):
		return Result.ok(_engine_adapter)
	return Result.err_code(
		ERR_NO_COMPATIBLE_ADAPTER,
		"No compatible video adapter found for format '.%s'." % clean_path.get_extension()
	)


func _resolve_stream_path(clean_path: String) -> String:
	if clean_path.begins_with("res://") and not OS.has_feature("editor"):
		return _cache_manager.resolve_playable_path(clean_path)
	return clean_path


func _cleanup_ephemeral_cache_if_needed() -> void:
	if _current_options == null or not _current_options.ephemeral_cache or _current_file.is_empty():
		return
	_cache_manager.evict_cached_file(_current_file, false)


static func _is_remote_uri(file_path: String) -> bool:
	return file_path.begins_with("http://") or file_path.begins_with("https://")


static func _path_exists_or_uri(file_path: String) -> bool:
	return true if _is_remote_uri(file_path) else SandboxFS.resource_or_file_exists(file_path)


func _on_stream_finished() -> void:
	set_process(false)
	_cache_manager.release_active_path()
	_cleanup_ephemeral_cache_if_needed()
	_restore_bgm()
	_set_state(State.FINISHED)
	playback_finished.emit()


func _duck_bgm() -> void:
	if _was_bgm_ducked or _audio_system == null:
		return
	_was_bgm_ducked = true
	_audio_system.duck_bgm(0.0, _get_duck_fade_seconds())


func _restore_bgm() -> void:
	if not _was_bgm_ducked or _audio_system == null:
		return
	_was_bgm_ducked = false
	_audio_system.unduck_bgm(_get_duck_fade_seconds())


func _get_duck_fade_seconds() -> float:
	return maxf(0.0, _current_options.duck_fade_seconds) if _current_options != null else 0.5


func _set_state(new_state: int) -> void:
	if _state == new_state:
		return
	var old_state := _state
	_state = new_state
	state_changed.emit(new_state, old_state)


func _emit_error(code: String, message: String) -> void:
	_log_error("[%s] %s" % [code, message])
	error_occurred.emit(code, message)


func _log_info(msg: String) -> void:
	if _logger != null:
		_logger.info("Video", msg)
	else:
		RawLog.write(LogLevel.INFO, "Video", msg)


func _log_error(msg: String) -> void:
	if _logger != null:
		_logger.error("Video", msg)
	else:
		RawLog.write(LogLevel.ERROR, "Video", msg)
#endregion
