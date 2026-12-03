# Framework · Video (跨平台视频播放与硬件加速驱动)

> 统一视频播放控制门面。封装底层跨平台解码器差异，透明桥接 `addons/` 中的官方跨端插件（PC 桌面端 FFmpeg GDExtension、Android ExoPlayer 原生插件、iOS AVPlayer 原生插件）与引擎内置软解播放器，提供极简纯粹的播放控制 API 与 BGM 自动避让协同。

```text
src/framework/servers/video/
├── _doc_video.md                          # 本文档
├── base_video_player.gd                   # 门面抽象基类 BaseVideoPlayer (App.video，详尽注释)
│
├── types/                                 # [公开契约] 外部业务与门面参数实体
│   ├── video_error.gd                     # 标准错误码命名空间 (VideoError)
│   ├── video_playback_state.gd            # 状态机定义与流转守卫 (VideoPlaybackState)
│   ├── video_play_options.gd              # 播放配置实体 (继承 BaseParams，支持流式 Builder 与字典序列化)
│   └── video_backend_type.gd              # 驱动类型枚举 (AUTO, ADDON_FFMPEG, NATIVE_MOBILE, ENGINE_THEORA)
│
└── internal/                                  # [私有收敛] 单一职责内部实现与组件（100% 零业务 UI 耦合）
	├── video_player.gd                    # 门面协调器 (实现 BaseVideoPlayer，负责状态机流转、多端路由与音画避让)
	├── video_stream_host.gd               # 桌面流离屏宿主与帧缓冲隔离器 (VideoStreamHost：透明离屏节点、首帧门控锁存、TextureRect 弱引用绑定、Standby 首帧挂起)
	├── video_prewarmer.gd                 # 异步预热调度器 (VideoPrewarmer：WorkerThreadPool 512KB moov 预读与 VideoStream LRU 预热池)
	├── video_cache_manager.gd             # 沙盒缓存治理器 (VideoCacheManager：user://video_cache 实体化、128MB LRU 裁剪、播完即焚)
	└── adapters/                          # 跨平台桥接适配器层
		├── video_player_adapter.gd        # 适配器基类接口 (带生命周期与能力查询)
		├── addon_video_adapter.gd         # 桥接 PC 桌面端 (Win/Mac/Linux) FFmpeg GDExtension
		├── native_mobile_video_adapter.gd # 桥接 移动端 (Android ExoPlayer / iOS AVPlayer) 原生插件
		└── engine_video_adapter.gd        # 兜底桥接 原生 VideoStreamPlayer (OGV Theora 免插件保底)

# 外部插件与跨平台预编译底座目录 (addons/):
addons/
├── ffmpeg/                                # GDExtension FFmpeg (PC 桌面与高级解码底座)
│   ├── ffmpeg.gdextension                 # GDExtension 跨平台描述 (Win/Linux/Mac)
│   ├── plugin.cfg                         # 编辑器插件声明
│   ├── export_plugin.gd                   # 跨平台导出插件 (自动打包 Windows DLL 与 Linux .so)
│   ├── win64/                             # Windows x86_64 全套 DLL + build_windows.bat + 说明
│   ├── linux64/                           # Linux x86_64 全套 .so + build_linux.sh + 说明
│   └── macos/                             # macOS 通用双架构 Framework/Dylib + build_macos.sh + 说明
├── video_player_android/                  # Android 原生硬件加速底座 (Media3 ExoPlayer)
│   ├── plugin.cfg                         # Godot 插件描述
│   ├── export_plugin.gd                   # Godot 导出插件 (自动注册 .gdap)
│   ├── godot_video_player.gdap            # Android 依赖描述 (Media3 ExoPlayer)
│   ├── godot_video_player.aar             # 预编译就绪 AAR 归档 (包含完整 classes.jar)
│   ├── build.gradle                       # Android Library Gradle 构建脚本
│   ├── build_android.sh                   # 打包与 --check 校验脚本 (支持 Gradle 与 javac 自动回退)
│   └── src/                               # 完整 Java 原生源码
└── video_player_ios/                      # iOS 原生硬件加速底座 (AVPlayer)
	├── plugin.cfg                         # Godot 插件描述
	├── export_plugin.gd                   # Godot 导出插件 (自动注册 .gdip)
	├── godot_video_player.gdip            # iOS 依赖描述 (链接 AVFoundation/AVKit)
	├── godot_video_player.a               # 预编译就绪静态库 (arm64 真实设备支持，导出注册入口)
	├── build_ios.sh                       # 静态库一键构建与 --check 校验脚本
	└── src/                               # 完整 Objective-C++ 原生源码
```

---

## 核心设计特性

1. **外部插件全解耦 (Addon Decoupling)**：
   - 业务代码严禁直接 import 或依赖 `addons/` 插件私有类名。全工程统一面向 `App.video` 编程。
   - `AddonVideoAdapter` 采用 `ClassDB` 动态反射探测技术，按需桥接 `FFmpegVideoStream`；
   - `NativeMobileVideoAdapter` 采用 `Engine.has_singleton(...)` 动态探测，精准桥接 Android `GodotVideoPlayer` 与 iOS `AVPlayer`；即使开发机未安装对应平台的二进制，也绝无语法报错，全员协作零障碍。
2. **多端双轨驱动策略 (Dual-Track Architecture)**：
   - **PC / 桌面端 (Windows / Linux / macOS)**：优先通过 `AddonVideoAdapter` 驱动，支持 MP4/MKV/H.264/H.265/VP9 全格式高清解码与 3D 材质投射。
   - **移动端 (Android / iOS)**：在导出预设启用并验证原生插件后，通过 `NativeMobileVideoAdapter` (ExoPlayer / AVPlayer) 驱动；插件不可用时返回标准错误或使用 `.ogv` fallback。
3. **渐进式优雅降级 (Graceful Degradation)**：
   - 当目标平台未启用专业插件或缺少外部动态库时，自动降级至内置 `EngineVideoAdapter`（`VideoStreamTheora`，播放 `.ogv`），绝不崩溃。
4. **状态机强约束流转 (State Machine Integrity)**：
   - `VideoPlaybackState` 内置合法状态流转矩阵 `VALID_TRANSITIONS`，严禁非法跳跃；提供 `is_active()` 与 `is_terminal()` 状态语义快速判断。
5. **参数契约实体化 (BaseParams Integration)**：
   - `VideoPlayOptions` 继承框架统一的 `BaseParams`，不仅支持流式链式配置（Fluent Builder），更原生具备 Dictionary 自动双向映射，场景间传参零样板代码。
6. **100% 零业务 UI 耦合与首帧防黑屏门控 (`VideoStreamHost`)**：
   - 框架层严禁内置创建任何业务 UI 按钮、圆角样式或独立 `CanvasLayer`，所有过场界面、跳过按钮、字幕与遮罩完全由业务层 `.tscn` 视图自主掌控；
   - `VideoStreamHost` 将底层 `VideoStreamPlayer` 置于离屏透明隔离态（`self_modulate.a = 0.0`、`size = Vector2.ZERO`、`mouse_filter = MOUSE_FILTER_IGNORE`），既保证引擎渲染管线持续刷新视频帧纹理，又彻底杜绝根视口 `(0, 0)` 裸绘穿帮；
   - `VideoStreamHost` 维护前后台帧缓冲锁存（`_latched_front_texture`）与弱引用画布绑定（`App.video.bind_display(texture_rect)`），仅当解码器输出有效宽高首帧（`width > 1 and height > 1`）时才锁存暴露、自动投射到业务 `TextureRect` 并触发 `first_frame_ready` 信号，停播（`stop()`）时立即清空缓冲，根除起播闪黑与旧视频尾帧残留。
7. **512KB 文件头（`moov`）异步预热与首帧挂起 (`VideoPrewarmer` & Standby)**：
   - `VideoPrewarmer` 通过 `WorkerThreadPool` 后台线程以 64KB 恒定分块流式预读视频前 512KB（覆盖 MP4 `ftyp` + `moov` 索引表 + 首个关键帧簇）打入操作系统文件页缓存（OS PageCache），并在移动端协同 `VideoCacheManager` 提前完成 `user://video_cache` 沙盒按需实体化；
   - 桌面端维护固定容量 LRU 的 `VideoStream` 预实例化池，并在播放器空闲时由 `VideoStreamHost` 进入静音首帧解码挂起态（Standby），使随后的 `open()` 或 `play_cutscene()` 达到 0ms 瞬时响应。
8. **沙盒视频缓存安全与生命周期治理 (`VideoCacheManager`)**：
   - `VideoCacheManager` 专职负责 `user://video_cache` 的 MD5 确定性路径实体化、128MB LRU 容量预算裁剪（`prune_cache`）与启动期残余 `.tmp`/`.swap_bak` 自动清理，使 `NativeMobileVideoAdapter` 保持纯粹的原生插件桥接职责；
   - `VideoPlayOptions.with_ephemeral_cache(true)` 支持敏感剧情视频“播完即焚”（播放完成、跳过或停止时自动抹除 `user://video_cache` 下的明文缓存文件），同时提供 `App.video.clear_cache()` 与 `App.video.get_cache_size_bytes()` 统一治理接口。
9. **显式依赖注入与正交音频避让 (Explicit DI & Orthogonal Audio Ducking)**：
   - `VideoPlayer` 声明 `MODULE_ID = &"video"` 与 `OPTIONAL_MODULES = [&"audio", &"logger"]`，由 `FrameworkRuntime` 显式构造注入 `BaseAudioSystem` 与 `BaseFrameworkLogger`，零 `App.xxx` 隐式耦合。
   - 视频播放时调用 `_audio_system.duck_bgm(0.0, duck_fade_seconds)` 进行**正交音画避让**（不污染用户设定的 BGM 音量滑块值）；视频停止、自然结束或异常退出时自动调用 `unduck_bgm(duck_fade_seconds)` 平滑恢复，并通过递增 `_operation_token` 与 `300s` 超时守卫杜绝异步过场协程竞态悬挂。

---

## 状态机流转图 (State Transition Diagram)

```mermaid
stateDiagram-v2
	[*] --> IDLE
	IDLE --> OPENING: open()
	OPENING --> PLAYING: auto_play == true
	OPENING --> STOPPED: auto_play == false
	OPENING --> ERROR: file not found / codec unsupported
	
	PLAYING --> PAUSED: pause()
	PAUSED --> PLAYING: resume()
	
	PLAYING --> FINISHED: natural end
	PLAYING --> STOPPED: stop()
	PAUSED --> STOPPED: stop()
	
	FINISHED --> PLAYING: replay / seek
	FINISHED --> STOPPED: stop()
	
	STOPPED --> PLAYING: play()
	STOPPED --> OPENING: open()
	
	ERROR --> OPENING: retry open()
	ERROR --> IDLE: dispose()
```

---

## 全平台底座就绪状态 (Platform Matrix)

| 平台 | 默认适配器 | 底座插件目录 | 二进制状态 | 交付文件 |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 64位** | `AddonVideoAdapter` (FFmpeg) | `addons/ffmpeg/win64/` | 预编译就绪，已配导出插件 | 全套 FFmpeg DLL + libgdffmpeg DLL + 导出保护 |
| **Linux 64位** | `AddonVideoAdapter` (FFmpeg) | `addons/ffmpeg/linux64/` | 预编译就绪，已配导出插件 | 全套 FFmpeg .so + libgdffmpeg .so + 导出保护 |
| **macOS** | `AddonVideoAdapter` (FFmpeg) | `addons/ffmpeg/macos/` | 编译就绪 (Universal arm64/x86_64) | 全套 FFmpeg dylib + libgdffmpeg.framework |
| **Android** | `NativeMobileVideoAdapter` (ExoPlayer) | `addons/video_player_android/` | 预编译就绪，默认打包完成 (含完整 classes.jar) | `godot_video_player.aar`, `.gdap`, 导出插件 |
| **iOS** | `NativeMobileVideoAdapter` (AVPlayer) | `addons/video_player_ios/` | 预编译就绪，默认打包完成 (arm64 静态库导出注册入口) | `godot_video_player.a`, `.gdip`, 导出插件 |

---

## 使用范式

### 1. 现代链式配置与基础播放
```gdscript
# 使用 Fluent Builder 构建强类型播放配置
var options := VideoPlayOptions.new() \
	.with_loop(false) \
	.with_auto_play(true) \
	.with_duck_bgm(true, 0.5) \
	.with_volume(0.9)

# 打开并播放视频
var result: Result = App.video.open("res://<module_assets>/videos/vid_intro.mp4", options)
if result.is_err():
	App.logger.error("Video", "打开视频失败 [%s]: %s" % [result.error_code(), result.error_message()])
	return

# 监听播放完成
App.video.playback_finished.connect(func() -> void:
	App.logger.info("Video", "剧情视频播放完毕")
	App.scene.replace("res://<target_scene>.tscn")
, CONNECT_ONE_SHOT)
```

### 2. 异步预热与剧情过场播放
```gdscript
@onready var cutscene_screen: TextureRect = $CutsceneScreen
@onready var skip_btn: Button = $SkipButton

func _ready() -> void:
	skip_btn.pressed.connect(func() -> void: App.video.stop())

func play_opening_cg() -> void:
	App.video.prewarm("res://<module_assets>/videos/vid_opening.mp4", true)

	var cutscene_opts := VideoPlayOptions.new() \
		.with_duck_bgm(true, 0.4) \
		.with_first_frame_gate(true, 0.5) \
		.with_ephemeral_cache(true)

	var result: Result = await App.video.play_cutscene(
		"res://<module_assets>/videos/vid_opening.mp4",
		cutscene_opts,
		cutscene_screen
	)
	if result.is_err():
		App.logger.error("Video", "过场播放异常: %s" % result.error_message())
		return

	App.scene.replace("res://<target_scene>.tscn")
```

### 3. 将视频画面绑定至常驻 UI / 3D 材质表面
```gdscript
@onready var preview_rect: TextureRect = $SkillPreviewRect

func show_skill_preview(video_path: String) -> void:
	# 方式 A：直接绑定业务 TextureRect（弱引用持有，首帧就绪自动赋纹理，stop() 自动清空）
	App.video.bind_display(preview_rect)
	App.video.open(video_path, VideoPlayOptions.new().with_loop(true).with_duck_bgm(false))

	# 方式 B：用于 3D 材质 Shader 时，监听 first_frame_ready 信号获取锁存纹理
	App.video.first_frame_ready.connect(func():
		tv_material.albedo_texture = App.video.get_video_texture()
	, CONNECT_ONE_SHOT)
```

### 4. 播放控制 (暂停 / 恢复 / 跳转 / 状态监听)
```gdscript
# 状态机监听
App.video.state_changed.connect(func(new_state: int, old_state: int):
	App.logger.debug("Video", "状态跃迁: %s -> %s" % [
		VideoPlaybackState.to_string_name(old_state),
		VideoPlaybackState.to_string_name(new_state)
	])
)

# 暂停与恢复 (全端生效，无论是原生 ExoPlayer/AVPlayer 还是桌面端 FFmpeg)
App.video.pause()
App.video.resume()

# 跳转至第 15 秒
App.video.seek(15.0)

# 停止播放并恢复 BGM
App.video.stop()
```
