# Runtime · Autoload 全局服务定位器与事件总线

> 在 `project.godot` 中自动挂载，作为业务层访问框架能力的唯一全局门户。

- [`app.gd`](app.gd)：`App` 聚合全部 17 大常驻服务公开门面，托管 [`FrameworkRuntime`](../framework_runtime.gd) 单飞启动、[`BaseStandaloneBoot`](../types/base_standalone_boot.gd) 单场景直跑桥接、上层前置逆序停机钩子 `register_upper_shutdown` 与系统前后台生命周期分发。
- [`event_bus.gd`](event_bus.gd)：`EventBus` 提供 `on_scoped` 节点生命周期绑定订阅，节点退树时自动解绑防泄漏。

## 暴露门面映射

| 门面属性 | 所属分域 | 公开门面脚本 |
| :--- | :--- | :--- |
| `App.env` | `platform` | [`RuntimeEnvironment`](../../platform/env/runtime_environment.gd) |
| `App.logger` | `core` / `platform` | [`BaseFrameworkLogger`](../../core/logging/base_framework_logger.gd) |
| `App.clock` | `systems` | [`ClockSystem`](../../systems/clock/clock_system.gd) |
| `App.asset` | `content` | [`BaseAssetSystem`](../../content/asset/base_asset_system.gd) |
| `App.input` | `device` | [`BaseInputSystem`](../../device/input/base_input_system.gd) |
| `App.haptic` | `device` | [`HapticFeedback`](../../device/haptic/haptic_feedback.gd) |
| `App.net` | `platform` | [`BaseNetworkClient`](../../platform/network/base_network_client.gd) |
| `App.patch` | `content` | [`BasePatchSystem`](../../content/patch/base_patch_system.gd) |
| `App.auth` | `platform` | [`AuthSystem`](../../platform/auth/auth_system.gd) |
| `App.storage` | `platform` | [`BaseStorageSystem`](../../platform/storage/base_storage_system.gd) |
| `App.locale` | `systems` | [`LocalizationSystem`](../../systems/locale/localization_system.gd) |
| `App.shader` | `media` | [`ShaderSystem`](../../media/shader/shader_system.gd) |
| `App.scene` | `content` | [`SceneRouter`](../../content/scene/scene_router.gd) |
| `App.display` | `device` | [`DisplaySystem`](../../device/display/display_system.gd) |
| `App.cursor` | `device` | [`CursorSystem`](../../device/cursor/cursor_system.gd) |
| `App.audio` | `media` | [`AudioSystem`](../../media/audio/audio_system.gd) |
| `App.video` | `media` | [`VideoPlayer`](../../media/video/video_player.gd) |
