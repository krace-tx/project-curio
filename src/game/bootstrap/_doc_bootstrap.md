# Game · Bootstrap 冷启管线与运维环境骨架

> 归属 `src/game/bootstrap/`，承载进程唯一冷启入口骨架与环境预设切换，零具体游戏业务与美术资产依赖。

```text
src/game/bootstrap/
|-- _doc_bootstrap.md
|-- boot_scene.tscn / boot_scene.gd
|-- boot_pipeline.gd
|-- types/
|   |-- base_app_manifest.gd
|   |-- boot_config.gd
|   |-- app_env_config.gd
|   |-- boot_context.gd
|   |-- boot_state.gd
|   `-- base_boot_step.gd
|-- steps/
|   |-- framework_boot_step.gd
|   |-- env_boot_step.gd
|   |-- patch_mount_boot_step.gd
|   |-- manifest_boot_step.gd
|   `-- shader_warmup_boot_step.gd
`-- configs/
    |-- boot_config.tres
    |-- env_registry.tres
    |-- env_local.tres
    |-- env_dev.tres
    |-- env_staging.tres
    `-- env_prod.tres
```

---

## 执行顺序与失败策略

| 顺序 | 步骤 | 核心动作 | 失败行为 |
| :--- | :--- | :--- | :--- |
| 1 | [`FrameworkBootStep`](steps/framework_boot_step.gd) | `App.bootstrap()`，按 `verify_native_ext` 执行原生扩展摘要核验 | 熔断 |
| 2 | [`EnvBootStep`](steps/env_boot_step.gd) | 读取 `App.env.get_preset()` 当前激活预设，下发 `logger / net / auth / storage / patch` 及 `ShieldRuntime` 钩子 | 熔断 |
| 3 | [`PatchMountBootStep`](steps/patch_mount_boot_step.gd) | `patch_enabled` 为真时执行 `record_boot_attempt()` 与 `mount_active_packs_on_boot()` | 熔断 |
| 4 | [`ManifestBootStep`](steps/manifest_boot_step.gd) | 校验 `boot_config.app_manifest` 并调用 [`BaseAppManifest.install_async`](types/base_app_manifest.gd) 完成宿主 UI、业务服务、路由与场景注入器装配 | 熔断 |
| 5 | [`ShaderWarmupBootStep`](steps/shader_warmup_boot_step.gd) | `boot_shader_config` 非空时激活 `ShaderSystem.SCOPE_BOOT` | 告警降级 |
| 6+ | 自定义 `BaseBootStep` | 按 `register_step()` 注册顺序执行 | 由 `is_critical()` 决定 |

---

## 配置边界与红线

- **依赖倒置清单注入**：[`configs/boot_config.tres`](configs/boot_config.tres) 通过 `app_manifest` 引用 [`../composition/game_manifest.tres`](../composition/game_manifest.tres)；当 `require_manifest` 开启而清单缺失时，启动首帧立即以 `Boot.MissingManifest` 熔断阻断空壳运行。
- **单场景 F6 自动直跑**：[`BootPipeline`](boot_pipeline.gd) 实现 [`BaseStandaloneBoot`](../../framework/runtime/types/base_standalone_boot.gd) 并经 `application/boot/standalone_provider_path` 注册至 `project.godot`，任意场景按 F6 直跑时自动执行完整 5 步装配链且跳过首屏跳转。
- **零资产与零业务引用**：`src/game/bootstrap/` 脚本仅依赖 [`src/framework/`](../../framework/_doc_framework.md)，严禁静态引用 `composition / ui / router / services / gameplay / scenes / widgets` 脚本或 `src/assets/` 美术资产。
