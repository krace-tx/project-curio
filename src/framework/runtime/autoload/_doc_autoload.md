# Runtime · Autoload 全局服务定位器与事件总线

> 在 `project.godot` 中自动挂载，作为业务层访问框架能力的唯一全局门户。

- [`app.gd`](app.gd)：`App` 聚合全部 17 大常驻服务抽象门面，托管 [`FrameworkRuntime`](../framework_runtime.gd) 单飞启动与系统前后台生命周期分发。
- [`event_bus.gd`](event_bus.gd)：`EventBus` 提供 `on_scoped` 节点生命周期绑定订阅，节点退树时自动解绑防泄漏。

## 暴露门面映射

| 门面属性 | 抽象基类 |
| :--- | :--- |
| `App.env` | [`BaseRuntimeEnvironment`](../../servers/env/base_runtime_environment.gd) |
| `App.logger` | [`BaseFrameworkLogger`](../../servers/logger/base_framework_logger.gd) |
| `App.clock` | [`BaseClockSystem`](../../servers/clock/base_clock_system.gd) |
| `App.asset` | [`BaseAssetSystem`](../../servers/asset/base_asset_system.gd) |
| `App.input` | [`BaseInputSystem`](../../servers/input/base_input_system.gd) |
| `App.haptic` | [`BaseHapticFeedback`](../../servers/haptic/base_haptic_feedback.gd) |
| `App.net` | [`BaseNetworkClient`](../../servers/network/base_network_client.gd) |
| `App.patch` | [`BasePatchSystem`](../../servers/patch/base_patch_system.gd) |
| `App.auth` | [`BaseAuthSystem`](../../servers/auth/base_auth_system.gd) |
| `App.storage` | [`BaseStorageSystem`](../../servers/storage/base_storage_system.gd) |
| `App.locale` | [`BaseLocalizationSystem`](../../servers/locale/base_localization_system.gd) |
| `App.shader` | [`BaseShaderSystem`](../../servers/shader/base_shader_system.gd) |
| `App.scene` | [`BaseSceneRouter`](../../servers/scene/base_scene_router.gd) |
| `App.display` | [`BaseDisplaySystem`](../../servers/display/base_display_system.gd) |
| `App.cursor` | [`BaseCursorSystem`](../../servers/cursor/base_cursor_system.gd) |
| `App.audio` | [`BaseAudioSystem`](../../servers/audio/base_audio_system.gd) |
| `App.video` | [`BaseVideoPlayer`](../../servers/video/base_video_player.gd) |
