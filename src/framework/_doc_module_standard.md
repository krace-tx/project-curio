# Framework 服务标准与工程治理规范

> 本规范是 `src/framework/` 下六大领域层与顶层 `runtime/` 组合根的最高治理标准。

---

## 一、 六域依赖分级与单向约束

| 依赖等级 | 合法范围 | 访问规则 |
| :--- | :--- | :--- |
| **Core 纯原语底座** | [`Result`](core/result/result.gd)、[`FrameworkError`](core/result/framework_error.gd)、[`BaseFrameworkLogger`](core/logging/base_framework_logger.gd)、[`TaskScope`](core/lifecycle/task_scope.gd)、[`BaseScopeWarmer`](core/lifecycle/base_scope_warmer.gd)、[`BudgetCache`](core/memory/budget_cache.gd)、[`BaseParams`](core/codec/base_params.gd) | 允许全部上层分域与 `runtime/` 直接引用；`core/` 严禁反向引用任何上层分域 |
| **分域单向依赖** | `platform -> core`、`device -> core`、`content -> {core, platform}`、`systems -> {core, content}`、`media -> {core, platform, content}` | 跨子系统依赖仅允许面向公开 `Base*` 抽象契约，由合规引擎 `R17` 静态校验 |
| **私有实现绝对隔离** | 任意子模块 `internal/` 目录下的实现类 | 严禁跨子模块或业务层直接引用，仅允许 `runtime/` 组合根实例化装配 |

- **六域禁 `App.xxx`**：`core`、`platform`、`content`、`media`、`device`、`systems` 六大领域内严禁隐式访问 `App.<service>`，强制显式构造注入。
- **子系统标准结构**：常驻服务子系统根目录放置 `base_*.gd` 抽象契约与 `_doc_<name>.md`，值对象与枚举放置 `types/`，私有实现放置 `internal/`。

---

## 二、 17 大常驻服务拓扑清单

所有常驻服务主实现类必须声明静态常量 `MODULE_ID`、`REQUIRED_MODULES`、`OPTIONAL_MODULES`，与 [`RuntimeManifest`](runtime/internal/runtime_manifest.gd) 逐项一致：

| 序号 | 所属分域 | 服务 ID | 公开门面 | 私有实现 | 强依赖 | 可选依赖 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 01 | `platform` | `&"env"` | `BaseRuntimeEnvironment` | `RuntimeEnvironment` | `[]` | `[]` |
| 02 | `platform` | `&"logger"` | `BaseFrameworkLogger` | `FrameworkLogger` | `[]` | `[&"env"]` |
| 03 | `systems` | `&"clock"` | `BaseClockSystem` | `ClockSystem` | `[]` | `[]` |
| 04 | `content` | `&"asset"` | `BaseAssetSystem` | `AssetSystem` | `[]` | `[]` |
| 05 | `device` | `&"input"` | `BaseInputSystem` | `InputSystem` | `[]` | `[&"logger"]` |
| 06 | `device` | `&"haptic"` | `BaseHapticFeedback` | `HapticFeedback` | `[]` | `[&"input"]` |
| 07 | `platform` | `&"net"` | `BaseNetworkClient` | `NetworkClient` | `[]` | `[&"logger"]` |
| 08 | `content` | `&"patch"` | `BasePatchSystem` | `PatchSystem` | `[&"net"]` | `[&"logger"]` |
| 09 | `platform` | `&"auth"` | `BaseAuthSystem` | `AuthSystem` | `[]` | `[&"logger", &"net"]` |
| 10 | `platform` | `&"storage"` | `BaseStorageSystem` | `StorageSystem` | `[]` | `[&"logger", &"net"]` |
| 11 | `systems` | `&"locale"` | `BaseLocalizationSystem` | `LocalizationSystem` | `[]` | `[]` |
| 12 | `media` | `&"shader"` | `BaseShaderSystem` | `ShaderSystem` | `[&"asset"]` | `[&"logger"]` |
| 13 | `content` | `&"scene"` | `BaseSceneRouter` | `SceneRouter` | `[&"asset"]` | `[&"shader", &"logger"]` |
| 14 | `device` | `&"display"` | `BaseDisplaySystem` | `DisplaySystem` | `[]` | `[&"logger"]` |
| 15 | `device` | `&"cursor"` | `BaseCursorSystem` | `CursorSystem` | `[]` | `[&"display", &"input", &"logger"]` |
| 16 | `media` | `&"audio"` | `BaseAudioSystem` | `AudioSystem` | `[]` | `[&"asset", &"logger"]` |
| 17 | `media` | `&"video"` | `BaseVideoPlayer` | `VideoPlayer` | `[]` | `[&"audio", &"logger"]` |

---

## 三、 五项验收标准

1. **依赖可控**：通过 [`FrameworkRuntime`](runtime/framework_runtime.gd) 拓扑校验与 `R01~R21` 合规门禁，零环路、零隐式 `App.xxx`、零跨分域反向引用。
2. **生命周期可靠**：严格状态机初始化、启动回滚与逆序停机；并发任务由 [`TaskScope`](core/lifecycle/task_scope.gd) 守卫防悬挂。
3. **失败可恢复**：存档具备 `.tmp` / `.bak` 自愈与 [`StorageMigrator`](platform/storage/internal/storage_migrator.gd) 版本迁移链；可失败接口返回 [`Result`](core/result/result.gd) 与 [`FrameworkError`](core/result/framework_error.gd)。
4. **行为可验证**：底层引擎 API 经 Adapter 隔离，支持无头编译与独立自测。
5. **运行可诊断**：`App.get_runtime_diagnostics()` 与 `TaskScope.get_diagnostics()` 输出结构化指标快照。
