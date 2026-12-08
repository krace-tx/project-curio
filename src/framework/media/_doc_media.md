# Media · 视听呈现、解码播控与着色器预热域

> 承载音频混音总线、视频解码播控与 GPU 着色器管线分帧预热，单向依赖 `core/`、`platform/`、`content/`，与 `systems/` 及 `device/` 正交解耦。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `audio/` | [`AudioSystem`](audio/audio_system.gd) | 多通道音频总线音量与正交静音合成、背景音乐交叉淡变与避让、高频防爆音音效声道池 | [`_doc_audio.md`](audio/_doc_audio.md) |
| `video/` | [`VideoPlayer`](video/video_player.gd) | FFmpeg 与引擎原生软解视频播控、离屏首帧防黑屏锁存、背景音乐自动避让与沙盒实体化缓存 | [`_doc_video.md`](video/_doc_video.md) |
| `shader/` | [`ShaderSystem`](shader/shader_system.gd) | 微缩暗箱自适应帧预算 GPU 管线预编译、跨作用域引用计数钉住租约与画质变更增量补烤 | [`_doc_shader.md`](shader/_doc_shader.md) |
