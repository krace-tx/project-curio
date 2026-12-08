# App · Boot

应用冷启入口与组合根，零业务与美术依赖。

```text
src/app/boot/
|-- boot_scene.tscn / boot_scene.gd
|-- boot_pipeline.gd
|-- types/
|   |-- boot_config.gd
|   |-- app_env_config.gd
|   |-- boot_context.gd
|   |-- boot_state.gd
|   `-- base_boot_step.gd
|-- steps/
|   |-- framework_boot_step.gd
|   |-- env_boot_step.gd
|   |-- patch_mount_boot_step.gd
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
| 4 | [`ShaderWarmupBootStep`](steps/shader_warmup_boot_step.gd) | `boot_shader_config` 非空时激活 `ShaderSystem.SCOPE_BOOT` | 告警降级 |
| 5+ | 自定义 `BaseBootStep` | 按 `register_step()` 注册顺序执行 | 由 `is_critical()` 决定 |

关键步失败后 [`BootState`](types/boot_state.gd) 进入 `FAILED` 并停驻在当前 `step_index`，调用 `retry_async()` 从失败步断点续跑，不重跑已通过步骤；全部就绪后释放临时步骤链。

---

## 配置边界

| 资产 | 作用域 | 负责项 | 不负责项 |
| :--- | :--- | :--- | :--- |
| [`configs/boot_config.tres`](configs/boot_config.tres) | 全环境共享 | `entry_scene_path`、`entry_transition`、`verify_native_ext`、`boot_shader_config` | 运维域名、玩家设置、业务表 |
| [`configs/env_registry.tres`](configs/env_registry.tres) | 环境预设注册与快捷切换 | 登记全部 `env_*.tres` 预设，检查器下拉切换 `active_id`、`release_id` 与快捷预览槽 `active_preset` | 具体端点字段 |
| [`configs/env_local.tres`](configs/env_local.tres) 等预设 | 单环境策略载体 | `env_id`、`is_production`、`min_log_level`、`api_base_url`、`service_endpoints`、`remote_auth_enabled`、`save_encryption_*`、`patch_*` | 明文加密口令、首屏路径 |

- **多地址路由**：`api_base_url` 为默认主地址，`service_endpoints` 按服务名映射独立主机如 `&"auth"`、`&"cdn"`、`&"ws"`；配置了 `&"auth"` 时自动将完整鉴权地址下发至 `App.auth`。
- **存档加密口令**：`.tres` 仅存开关与策略，发布构建须提前经 `set_save_passphrase_provider()` 注入密钥回调，缺失时发布态熔断。

---

## 热更新与红线约束

- **冷启只做纯本地预挂**：`boot` 仅负责阶段 1 的 `record_boot_attempt()` 崩溃回滚与 `mount_active_packs_on_boot()` 预挂载，不发起远端下载。
- **远端检更归首屏**：阶段 2 的 `check_boot_update_async()`、强更拦截、下载进度条与 `RESTART_REQUIRED` 提示由首屏模块承接。
- **看门狗健康闭环**：`entry_scene_path` 留空时由 `BootScene` 自动调用 `confirm_boot_healthy()`；接入业务首屏后须在首屏稳定渲染时显式调用 `BootPipeline.shared().confirm_boot_healthy()`，避免累计未确认次数触发误回滚。
- **零资产与零业务引用**：`boot` 严禁静态引用 `src/features/` 脚本或游戏美术资产，避免锁定按需分包热更。

---

## 接入用法

```gdscript
# 编辑器 F6 单场景独立运行保底
var res: Result = await BootPipeline.ensure_ready_async()
if res.is_err():
	return

# 扩展自定义冷启步骤
BootPipeline.shared().register_step(CustomSystemsBootStep.new())

# 首屏稳定渲染后确认看门狗健康
BootPipeline.shared().confirm_boot_healthy()

# 按命名域解析多主机地址
var env_cfg: AppEnvConfig = BootPipeline.shared().context.env_config
var url: String = env_cfg.resolve_url("/manifest/notice.json", &"cdn")
```
