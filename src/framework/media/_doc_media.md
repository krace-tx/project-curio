# Media · 视听呈现、解码播控与着色器预热域

> 承载音频混音总线、跨端视频硬解缓存播控与 GPU 着色器管线分帧预热，单向依赖 `core/`、`platform/`、`content/`，与 `systems/` 及 `device/` 正交解耦。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `audio/` | [`BaseAudioSystem`](audio/base_audio_system.gd) | 多通道音频总线音量与正交静音合成、BGM 淡入淡出与避让、高频防爆音 SFX 对象池 | [`_doc_audio.md`](audio/_doc_audio.md) |
| `video/` | [`BaseVideoPlayer`](video/base_video_player.gd) | 引擎原生、FFmpeg 与移动端硬解多后端视频播控、BGM 自动避让与远端流本地缓存 | [`_doc_video.md`](video/_doc_video.md) |
| `shader/` | [`BaseShaderSystem`](shader/base_shader_system.gd) | 实现 `BaseScopeWarmer` 租约契约，提供微缩暗箱自适应帧预算 GPU PSO 预编译与增量补烤 | [`_doc_shader.md`](shader/_doc_shader.md) |
