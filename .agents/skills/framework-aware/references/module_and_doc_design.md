# Skill Wiki · 模块架构设计与文档编写蓝图

> **Wiki 定位**：新建或重构 `src/framework/` 与业务模块及维护 `_doc_*.md` 时遵循的标准蓝图。

---

## 一、 Framework 常驻服务三段蓝图

`src/framework/servers/<server>/` 保持引擎无关纯基建结构，内部严禁调用 `App.xxx`：

```text
src/framework/servers/<server>/
├── _doc_<server>.md
├── base_<server>_*.gd
├── types/
└── internal/
```

---

## 二、 Framework Core 五域划分

`src/framework/core/` 统一收口零向上依赖内核能力，禁止 `core/utils/` 与单文件嵌套分类目录：

| 目录 | 归属能力 | 代表类 |
| :--- | :--- | :--- |
| [`core/types/`](../../../../src/framework/core/types/_doc_types.md) | 跨模块结果、错误、日志分级、焦点策略与基础值域原语 | `Result`、`FrameworkError`、`LogLevel`、`RawLog`、`FocusPausePolicy`、`Uuid`、`Version`、`TimeFormat` |
| [`core/async/`](../../../../src/framework/core/async/_doc_async.md) | 协程取消守卫与单定时器冷却调度 | `TaskScope`、`CancellationToken`、`CooldownScheduler` |
| [`core/codec/`](../../../../src/framework/core/codec/_doc_codec.md) | 参数基类、四位一体编解码与 Schema 注册表 | `BaseParams`、`ResourceCodec`、`ScriptSchemaRegistry`、`VariantCodec`、`ImageCodec`、`ZstdCodec` |
| [`core/io/`](../../../../src/framework/core/io/_doc_io.md) | 沙盒文件系统、零 `DirAccess` 文件读写与密码学原语 | `SandboxFS`、`FileIO`、`CryptoDigest`、`CryptoCipher` |
| [`core/object/`](../../../../src/framework/core/object/_doc_object.md) | 字节预算缓存、内存计量、节点树与空间数学 | `BudgetCache`、`MemoryMeter`、`NodeTree`、`SpatialMath` |

---

## 三、 活体文档与代码注释规范

- `src/framework/` 根部、[`core/`](../../../../src/framework/core/_doc_core.md) 及 5 个子域、[`servers/`](../../../../src/framework/servers/_doc_servers.md) 及 17 个服务、[`runtime/`](../../../../src/framework/runtime/_doc_runtime.md) 与 [`autoload/`](../../../../src/framework/runtime/autoload/_doc_autoload.md) 必须维护对应 `_doc_*.md`。
- 文档内所有 Markdown 相对路径链接必须 100% 指向真实磁盘文件。
- 公开类、全局常量、核心变量与方法必须保留清晰 `##` 文档注释。
