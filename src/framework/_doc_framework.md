# Framework 架构设计与工程总纲

> Framework 是游戏业务之下的纯技术基建层，零业务代码与业务资产耦合，独立归属 `framework.spck`。
> 按严格三层单向 DAG 组织：`runtime -> servers -> core`。

```text
src/framework/
├── pack.json
├── core/        # L0 零向上依赖内核：types / async / codec / io / object
├── servers/     # L1 17 大引擎级常驻服务：base_*.gd 公开门面 + types/ 契约 + internal/ 私有实现
└── runtime/     # L2 唯一组合根：autoload/ + FrameworkRuntime + NativeExtGuard + types/ + internal/
```

---

## 一、 全局分层与依赖铁律

1. **三层单向不可逆**：业务层仅调用 `runtime` 暴露的 `App.<service>`、`EventBus` 与 `core/` / `servers/` 公开契约；框架内严禁 `core -> servers`、`core -> runtime` 或 `servers -> runtime` 反向引用。
2. **面向门面编程**：`servers/` 之间禁止访问 `App.xxx`，所有跨服务依赖均声明在 `REQUIRED_MODULES` / `OPTIONAL_MODULES`，由 [`FrameworkRuntime`](runtime/framework_runtime.gd) 通过构造注入公开 `Base*` 门面。
3. **私有实现绝对隔离**：外部代码严禁引用或实例化任意 `internal/` 目录下的实现类、Driver 或 Adapter。
4. **内核角色文法**：`core/` 采用值域原语、编解码与格式器、对象机制与单轴 I/O 安全四类命名，禁止 `core/utils/` 与 `*Utils` / `*Helper` / `*Ops` 后缀。

---

## 二、 目录索引

| 分层 | 目录 | 核心能力 | 详细文档 |
| :--- | :--- | :--- | :--- |
| **Core · Types** | `core/types/` | `Result`、`FrameworkError`、`LogLevel`、`RawLog`、`FocusPausePolicy`、`Uuid`、`Version`、`TimeFormat` | [`_doc_types.md`](core/types/_doc_types.md) |
| **Core · Async** | `core/async/` | `TaskScope`、`CancellationToken`、`CooldownScheduler` | [`_doc_async.md`](core/async/_doc_async.md) |
| **Core · Codec** | `core/codec/` | `BaseParams`、`ResourceCodec`、`ScriptSchemaRegistry`、`VariantCodec`、`ImageCodec`、`ZstdCodec` | [`_doc_codec.md`](core/codec/_doc_codec.md) |
| **Core · IO** | `core/io/` | `SandboxFS`、`FileIO`、`CryptoDigest`、`CryptoCipher` | [`_doc_io.md`](core/io/_doc_io.md) |
| **Core · Object** | `core/object/` | `BudgetCache`、`MemoryMeter`、`NodeTree`、`SpatialMath` | [`_doc_object.md`](core/object/_doc_object.md) |
| **Servers** | `servers/` | 17 大常驻引擎服务门面与私有实现 | [`_doc_servers.md`](servers/_doc_servers.md) |
| **Runtime** | `runtime/` | `App`、`EventBus`、`FrameworkRuntime`、`NativeExtGuard` | [`_doc_runtime.md`](runtime/_doc_runtime.md) |
| **治理规范** | `_doc_module_standard.md` | 依赖分级、17 大服务拓扑清单与五项完成验收标准 | [`_doc_module_standard.md`](_doc_module_standard.md) |
