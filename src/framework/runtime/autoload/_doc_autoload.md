# Runtime · Autoload 全局服务定位器与事件总线

> 在 `project.godot` 中自动挂载，作为业务层访问框架能力的唯一全局门户。

- [`app.gd`](app.gd)：`App` 聚合全部 17 大常驻服务抽象门面，托管 [`FrameworkRuntime`](../framework_runtime.gd) 单飞启动与系统前后台生命周期分发。
- [`event_bus.gd`](event_bus.gd)：`EventBus` 提供 `on_scoped` 节点生命周期绑定订阅，节点退树时自动解绑防泄漏。

## 暴露门面映射

| 门面属性 | 所属分域 | 抽象基类 |
| :--- | :--- | :--- |
| `App.env` | `platform` | [`BaseRuntimeEnvironment`](../../platform/env/base_runtime_environment.gd) |
| `App.logger` | `core` / `platform` | [`BaseFrameworkLogger`](../../core/logging/base_framework_logger.gd) |
| `App.clock` | `systems` | [`BaseClockSystem`](../../systems/clock/base_clock_system.gd) |
| `App.asset` | `content` | [`BaseAssetSystem`](../../content/asset/base_asset_system.gd) |
| `App.input` | `device` | [`BaseInputSystem`](../../device/input/base_input_system.gd) |
| `App.haptic` | `device` | [`BaseHapticFeedback`](../../device/haptic/base_haptic_feedback.gd) |
| `App.net` | `platform` | [`BaseNetworkClient`](../../platform/network/base_network_client.gd) |
| `App.patch` | `content` | [`BasePatchSystem`](../../content/patch/base_patch_system.gd) |
| `App.auth` | `platform` | [`BaseAuthSystem`](../../platform/auth/base_auth_system.gd) |
| `App.storage` | `platform` | [`BaseStorageSystem`](../../platform/storage/base_storage_system.gd) |
| `App.locale` | `systems` | [`BaseLocalizationSystem`](../../systems/locale/base_localization_system.gd) |
| `App.shader` | `media` | [`BaseShaderSystem`](../../media/shader/base_shader_system.gd) |
| `App.scene` | `content` | [`BaseSceneRouter`](../../content/scene/base_scene_router.gd) |
| `App.display` | `device` | [`BaseDisplaySystem`](../../device/display/base_display_system.gd) |
| `App.cursor` | `device` | [`BaseCursorSystem`](../../device/cursor/base_cursor_system.gd) |
| `App.audio` | `media` | [`BaseAudioSystem`](../../media/audio/base_audio_system.gd) |
| `App.video` | `media` | [`BaseVideoPlayer`](../../media/video/base_video_player.gd) |
