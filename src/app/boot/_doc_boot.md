# App · Boot

应用冷启入口与组合根，零业务与美术依赖。

```text
src/app/boot/
├── boot_scene.tscn / boot_scene.gd        # 主场景入口与故障重试兜底
├── boot_pipeline.gd                       # 单飞幂等冷启编排器
├── types/
│   ├── boot_config.gd                     # 跨环境共享冷启配置
│   ├── app_env_config.gd                  # 分档位运维环境配置与多域名解析
│   ├── boot_context.gd                    # 步骤间共享上下文
│   ├── boot_state.gd                      # 阶段、当前步、耗时与末次错误快照
│   └── base_boot_step.gd                  # 可插拔步骤抽象契约
├── steps/
│   ├── framework_boot_step.gd             # 1. 内核装配与原生扩展校验
│   ├── env_boot_step.gd                   # 2. 环境档案下发与 Shield 钩子注册
│   ├── patch_mount_boot_step.gd           # 3. 看门狗计数与本地补丁预挂载
│   └── shader_warmup_boot_step.gd         # 4. 公共常驻着色器分帧预热
└── configs/
	├── boot_config.tres
	├── env_local.tres
	├── env_dev.tres
	├── env_staging.tres
	└── env_prod.tres
```

---

## 执行顺序与失败策略

| 顺序 | 步骤 | 核心动作 | 失败行为 |
| :--- | :--- | :--- | :--- |
| 1 | [`FrameworkBootStep`](steps/framework_boot_step.gd) | `App.bootstrap()`，按 `verify_native_ext` 执行 `NativeExtGuard.verify_binary_integrity()` | 熔断 |
| 2 | [`EnvBootStep`](steps/env_boot_step.gd) | 按 `App.env.get_tier()` 加载 `configs/env_*.tres`，下发 `logger / net / auth / storage / patch` 及 `ShieldRuntime` 钩子 | 熔断 |
| 3 | [`PatchMountBootStep`](steps/patch_mount_boot_step.gd) | `patch_enabled` 为真时执行 `record_boot_attempt()` 与 `mount_active_packs_on_boot()` | 熔断 |
| 4 | [`ShaderWarmupBootStep`](steps/shader_warmup_boot_step.gd) | `boot_shader_config` 非空时激活 `BaseShaderSystem.SCOPE_BOOT` | 告警降级 |
| 5+ | 自定义 `BaseBootStep` | 按 `register_step()` 注册顺序执行 | 由 `is_critical()` 决定 |

关键步失败后 [`BootState`](types/boot_state.gd) 进入 `FAILED` 并停驻在当前 `step_index`，调用 `retry_async()` 从失败步断点续跑，不重跑已通过步骤；全部就绪后释放临时步骤链。

---

## 配置边界

| 资产 | 作用域 | 负责项 | 不负责项 |
| :--- | :--- | :--- | :--- |
| [`configs/boot_config.tres`](configs/boot_config.tres) | 全环境共享 | `entry_scene_path`、`entry_transition`、`verify_native_ext`、`boot_shader_config` | 运维域名、玩家设置、业务表 |
| [`configs/env_local.tres`](configs/env_local.tres) 等 4 份 | 按 `LOCAL / DEV / STAGING / PROD` 切换 | `min_log_level`、`api_base_url`、`service_endpoints`、`remote_auth_enabled`、`save_encryption_*`、`patch_*` | 明文加密口令、首屏路径 |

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
