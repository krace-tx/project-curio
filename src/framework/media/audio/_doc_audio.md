# Framework · Audio

> 音频总线音量管理、背景音乐双通道交叉淡变、正交音画避让与 16 通道音效池服务，公开门面为 [`AudioSystem`](audio_system.gd)，通过 `App.audio` 访问。

```text
src/framework/media/audio/
|-- _doc_audio.md
|-- audio_system.gd
`-- internal/
    |-- bgm_player.gd
    `-- sfx_pool.gd
```

## 核心设计特性

1. **同步热路径直通**：`play_bgm` 与 `play_sfx` 同时支持资源路径与 `AudioStream`，命中 [`BaseAssetSystem`](../../content/asset/base_asset_system.gd) 缓存时零协程瞬发播放。
2. **无损循环与切歌竞态守卫**：`BgmPlayer` 通过播放器信号循环重播而不篡改共享资源属性，递增请求号自动拦截过期异步回调。
3. **正交音画避让与后台静音**：将用户设定音量、系统避让系数与窗口失焦后台静音完全正交分离，永不覆写玩家设置值。
4. **16 通道空闲优先音效池**：`SfxPool` 优先使用空闲声道并在满载时抢占最早声道，内置 30ms 同音限频防爆音。
