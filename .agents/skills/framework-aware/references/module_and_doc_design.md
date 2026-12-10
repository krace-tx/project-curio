# 模块架构设计与文档蓝图

## 一、Framework 子系统双形态

1. **多方契约子系统** `logger / asset / input / net / patch / storage`：根目录放置 `_doc_<mod>.md` 与 `@abstract base_<mod>_*.gd`，实现置于 `internal/`，公开值类型置于 `types/`。
2. **叶节点服务子系统** `env / clock / haptic / auth / locale / shader / scene / display / cursor / audio / video`：根目录放置 `_doc_<mod>.md` 与具体主门面 `<mod>_*.gd`，私有协作类置于 `internal/`，公开配置置于 `types/`。
3. **纯静态能力模块** `platform/io`：根目录直接放置 `_doc_io.md`、`sandbox_fs.gd` 与 `file_io.gd`。

## 二、Core 八子域

| 目录 | 代表类 |
| :--- | :--- |
| [`core/result/`](../../../../src/framework/core/result/_doc_result.md) | `Result`、`FrameworkError` |
| [`core/logging/`](../../../../src/framework/core/logging/_doc_logging.md) | `BaseFrameworkLogger`、`LogLevel`、`RawLog` |
| [`core/lifecycle/`](../../../../src/framework/core/lifecycle/_doc_lifecycle.md) | `TaskScope`、`NodeTree`、`FocusPausePolicy` |
| [`core/async/`](../../../../src/framework/core/async/_doc_async.md) | `CancellationToken`、`CooldownScheduler` |
| [`core/codec/`](../../../../src/framework/core/codec/_doc_codec.md) | `BaseParams`、`ResourceCodec`、`ScriptSchemaRegistry`、`VariantCodec`、`ImageCodec`、`ZstdCodec` |
| [`core/memory/`](../../../../src/framework/core/memory/_doc_memory.md) | `BudgetCache`、`MemoryMeter` |
| [`core/crypto/`](../../../../src/framework/core/crypto/_doc_crypto.md) | `CryptoDigest`、`CryptoCipher`、`Uuid` |
| [`core/math/`](../../../../src/framework/core/math/_doc_math.md) | `SpatialMath` |

## 三、环境预设与寻址分包

- **环境预设**：[`EnvPreset`](../../../../src/framework/platform/env/types/env_preset.gd) 挂载至 `@tool` [`EnvRegistry`](../../../../src/framework/platform/env/types/env_registry.gd) 资源 [`env_registry.tres`](../../../../src/game/bootstrap/configs/env_registry.tres)，经 `application/env/registry_path` 绑定并在 Inspector 下拉切换；运行期优先级为 `--env=<id>` ➔ `GAME_ENV` ➔ `env_<id>` Tag ➔ `active_env_id`。
- **寻址分包**：分组资源存于 [`addressables/groups/`](../../../../addressables/_doc_addressables.md)，启动步 [`env_boot_step.gd`](../../../../src/game/bootstrap/steps/env_boot_step.gd) 经 `Addressables.configure_hooks` 桥接 `App.patch` 与 `App.asset`。

## 四、活体文档与注释

- 框架各域、八内核子域、17 子系统及活跃业务模块必配 `_doc_<name>.md`，Markdown 相对路径链接必须全部有效。
- 复杂模块顶部、全局常量与公开方法编写 `##` 文档注释，注释禁止括号举例赘述。
