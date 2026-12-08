# Framework 六域正交架构与工程总纲

> Framework 是游戏业务之下的纯技术基建层，零业务代码与业务资产耦合，独立归属 `framework.spck`。
> 采用 **六大领域层 + 唯一组合根 `runtime/`** 的有向无环拓扑组织。

```text
src/framework/
├── pack.json
├── core/
├── platform/
├── content/
├── media/
├── device/
├── systems/
└── runtime/
```

---

## 一、 全局分层与单向依赖铁律

1. **六域单向无环**：`core` 零向上依赖；`platform` 与 `device` 仅依赖 `core`；`content` 依赖 `core` 与 `platform`；`systems` 仅消费 `core` 与 `content` 并与 `platform`、`media`、`device` 完全正交；`media` 依赖 `core`、`platform`、`content`；`runtime` 作为唯一组合根装配全部六域。
2. **面向门面编程**：六大领域内严禁隐式访问 `App.xxx`，所有跨服务依赖均声明在 `REQUIRED_MODULES` 或 `OPTIONAL_MODULES`，由 [`FrameworkRuntime`](runtime/framework_runtime.gd) 显式构造注入公开 `Base*` 契约或回调钩子。
3. **私有实现绝对隔离**：外部模块与跨子模块代码严禁引用或实例化任意 `internal/` 目录下的私有实现类、Driver 或 Adapter。
4. **内核角色文法**：`core/` 按精确单一职责划分为八大能力子域，严禁出现 `utils/`、`types/`、`object/` 等杂物袋目录及 `*Utils` / `*Helper` / `*Ops` 后缀。

---

## 二、 目录索引

| 分域 | 目录 | 核心能力 | 详细文档 |
| :--- | :--- | :--- | :--- |
| **Core** | `core/` | 错误值单子、日志契约、生命周期作用域、异步取消、内存编解码、预算缓存、密码学与空间数学 | [`_doc_core.md`](core/_doc_core.md) |
| **Platform** | `platform/` | 沙盒文件读写、运行环境、分级日志落盘、弱网 HTTP、原子加密与云端存储、平台换票鉴权 | [`_doc_platform.md`](platform/_doc_platform.md) |
| **Content** | `content/` | 资产并发加载与缓存、外部图像解码、分包热更挂载、两阶段无黑幕场景栈路由 | [`_doc_content.md`](content/_doc_content.md) |
| **Media** | `media/` | 多通道音频总线播控、跨端视频硬解与缓存代理、着色器分帧预热管线 | [`_doc_media.md`](media/_doc_media.md) |
| **Device** | `device/` | 画布分层与防越界窗口、输入设备与改键路由、双轨自定义光标、硬件触觉反馈 | [`_doc_device.md`](device/_doc_device.md) |
| **Systems** | `systems/` | 防改时权威单调时钟与时间格式化、多语言翻译表与区域回退服务 | [`_doc_systems.md`](systems/_doc_systems.md) |
| **Runtime** | `runtime/` | `App`、`EventBus`、`FrameworkRuntime`、`NativeExtGuard` | [`_doc_runtime.md`](runtime/_doc_runtime.md) |
| **治理规范** | `_doc_module_standard.md` | 六域依赖矩阵、17 大常驻服务拓扑清单与五项验收标准 | [`_doc_module_standard.md`](_doc_module_standard.md) |
