# Servers 引擎级常驻服务层

> 归属 L1 常驻服务层，包含 17 个正交垂直服务，统一遵循 `base_*.gd` 公开门面 + `types/` 契约 + `internal/` 私有实现三段规范。

| 服务目录 | 公开门面 | 详细文档 |
| :--- | :--- | :--- |
| `asset/` | [`BaseAssetSystem`](asset/base_asset_system.gd) | [`_doc_asset.md`](asset/_doc_asset.md) |
| `audio/` | [`BaseAudioSystem`](audio/base_audio_system.gd) | [`_doc_audio.md`](audio/_doc_audio.md) |
| `auth/` | [`BaseAuthSystem`](auth/base_auth_system.gd) | [`_doc_auth.md`](auth/_doc_auth.md) |
| `clock/` | [`BaseClockSystem`](clock/base_clock_system.gd) | [`_doc_clock.md`](clock/_doc_clock.md) |
| `cursor/` | [`BaseCursorSystem`](cursor/base_cursor_system.gd) | [`_doc_cursor.md`](cursor/_doc_cursor.md) |
| `display/` | [`BaseDisplaySystem`](display/base_display_system.gd) | [`_doc_display.md`](display/_doc_display.md) |
| `env/` | [`BaseRuntimeEnvironment`](env/base_runtime_environment.gd) | [`_doc_env.md`](env/_doc_env.md) |
| `haptic/` | [`BaseHapticFeedback`](haptic/base_haptic_feedback.gd) | [`_doc_haptic.md`](haptic/_doc_haptic.md) |
| `input/` | [`BaseInputSystem`](input/base_input_system.gd) | [`_doc_input.md`](input/_doc_input.md) |
| `locale/` | [`BaseLocalizationSystem`](locale/base_localization_system.gd) | [`_doc_locale.md`](locale/_doc_locale.md) |
| `logger/` | [`BaseFrameworkLogger`](logger/base_framework_logger.gd) | [`_doc_logger.md`](logger/_doc_logger.md) |
| `network/` | [`BaseNetworkClient`](network/base_network_client.gd) | [`_doc_network.md`](network/_doc_network.md) |
| `patch/` | [`BasePatchSystem`](patch/base_patch_system.gd) | [`_doc_patch.md`](patch/_doc_patch.md) |
| `scene/` | [`BaseSceneRouter`](scene/base_scene_router.gd) | [`_doc_scene.md`](scene/_doc_scene.md) |
| `shader/` | [`BaseShaderSystem`](shader/base_shader_system.gd) | [`_doc_shader.md`](shader/_doc_shader.md) |
| `storage/` | [`BaseStorageSystem`](storage/base_storage_system.gd) | [`_doc_storage.md`](storage/_doc_storage.md) |
| `video/` | [`BaseVideoPlayer`](video/base_video_player.gd) | [`_doc_video.md`](video/_doc_video.md) |
