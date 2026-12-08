# Framework · Video

> 视频播控、离屏首帧防黑屏锁存与背景音乐正交避让服务，公开门面为 [`VideoPlayer`](video_player.gd)，通过 `App.video` 访问。

```text
src/framework/media/video/
|-- _doc_video.md
|-- video_player.gd
|-- types/
|   `-- video_play_options.gd
`-- internal/
    |-- video_stream_host.gd
    |-- video_cache_manager.gd
    |-- addon_video_adapter.gd
    `-- engine_video_adapter.gd
```

## 核心设计特性

1. **解码器透明降级**：[`AddonVideoAdapter`](internal/addon_video_adapter.gd) 动态探测 `FFmpegVideoStream` 解码现代视频格式，未安装扩展时平滑回退至 [`EngineVideoAdapter`](internal/engine_video_adapter.gd) 原生 Theora 软解。
2. **零业务界面耦合与首帧门控**：[`VideoStreamHost`](internal/video_stream_host.gd) 维护离屏透明播放节点、有效首帧锁存、静音首帧挂起与弱引用 `TextureRect` 投射，根除起播闪黑与旧视频尾帧残留。
3. **沙盒实体化缓存治理**：[`VideoCacheManager`](internal/video_cache_manager.gd) 负责导出封包内视频向 `user://cache/video` 按需物化、128MB 容量裁剪与播完即焚清理。
4. **正交背景音乐避让**：播放期自动驱动 [`AudioSystem`](../audio/audio_system.gd) 平滑压低背景音乐，停止或结束时自动恢复。
