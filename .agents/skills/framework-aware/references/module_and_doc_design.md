# Skill Wiki · 模块架构设计与文档编写蓝图

> **Wiki 定位**：新建或重构 `src/framework/` 与业务模块及维护 `_doc_*.md` 时遵循的标准蓝图。

---

## 一、 Framework 分域子系统三段蓝图

`src/framework/<domain>/<module>/` 保持业务无关纯基建结构，内部严禁调用 `App.xxx`：

```text
src/framework/<domain>/<module>/
├── _doc_<module>.md
├── base_<module>_*.gd
├── types/
└── internal/
```

---

## 二、 Framework Core 八子域划分

`src/framework/core/` 统一收口零磁盘 I/O、零向上依赖的内核能力，严禁 `utils/`、`types/`、`object/` 杂物袋：

| 目录 | 归属能力 | 代表类 |
| :--- | :--- | :--- |
| [`core/result/`](../../../../src/framework/core/result/_doc_result.md) | 错误值与结果单子 | `Result`、`FrameworkError` |
| [`core/logging/`](../../../../src/framework/core/logging/_doc_logging.md) | 日志抽象契约、分级与降级输出 | `BaseFrameworkLogger`、`LogLevel`、`RawLog` |
| [`core/lifecycle/`](../../../../src/framework/core/lifecycle/_doc_lifecycle.md) | 节点树生命周期、协程作用域、预热租约与失焦裁决 | `TaskScope`、`NodeTree`、`BaseScopeWarmer`、`FocusPausePolicy` |
| [`core/async/`](../../../../src/framework/core/async/_doc_async.md) | 协作式取消令牌与单定时器冷却调度 | `CancellationToken`、`CooldownScheduler` |
| [`core/codec/`](../../../../src/framework/core/codec/_doc_codec.md) | 内存参数契约、反射模具与 ZSTD 字节帧压缩 | `BaseParams`、`ResourceCodec`、`ScriptSchemaRegistry`、`VariantCodec`、`ZstdCodec` |
| [`core/memory/`](../../../../src/framework/core/memory/_doc_memory.md) | 字节预算缓存容器与常数级内存体积估算 | `BudgetCache`、`MemoryMeter` |
| [`core/crypto/`](../../../../src/framework/core/crypto/_doc_crypto.md) | 纯内存摘要签名、认证加密信封与随机 UUID | `CryptoDigest`、`CryptoCipher`、`Uuid` |
| [`core/math/`](../../../../src/framework/core/math/_doc_math.md) | 零开方空间几何、双向网格拓扑与跨画布投影 | `SpatialMath` |

---

## 三、 活体文档与代码注释规范

- `src/framework/` 根部、[`core/`](../../../../src/framework/core/_doc_core.md) 及 8 个子域、[`platform/`](../../../../src/framework/platform/_doc_platform.md)、[`content/`](../../../../src/framework/content/_doc_content.md)、[`media/`](../../../../src/framework/media/_doc_media.md)、[`device/`](../../../../src/framework/device/_doc_device.md)、[`systems/`](../../../../src/framework/systems/_doc_systems.md) 及其全部子模块、[`runtime/`](../../../../src/framework/runtime/_doc_runtime.md) 与 [`autoload/`](../../../../src/framework/runtime/autoload/_doc_autoload.md) 必须维护对应 `_doc_*.md`。
- 文档内所有 Markdown 相对路径链接必须 100% 指向真实磁盘文件。
- 复杂模块顶部编写详细结构注释，重要全局常量、参数与核心方法补充职责、参数与返回值 `##` 文档注释。
