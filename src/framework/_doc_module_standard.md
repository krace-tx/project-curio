# Framework 服务标准与工程治理规范

> 本规范是 `src/framework/` 下全部核心内核与常驻服务的最高治理标准。

---

## 一、 依赖分级与单向约束

| 依赖等级 | 合法范围 | 访问规则 |
| :--- | :--- | :--- |
| **Core 依赖** | [`Result`](core/types/result.gd)、[`FrameworkError`](core/types/framework_error.gd)、[`TaskScope`](core/async/task_scope.gd)、[`BudgetCache`](core/object/budget_cache.gd)、[`BaseParams`](core/codec/base_params.gd)、[`FileIO`](core/io/file_io.gd)、[`SandboxFS`](core/io/sandbox_fs.gd) | 允许全部 `servers/` 与 `runtime/` 直接引用；`core/` 严禁反向引用 `servers/` 或 `runtime/` |
| **Server 公开门面依赖** | `AudioSystem` 引用 `BaseAssetSystem` 与 `BaseFrameworkLogger` | 必须在 `REQUIRED_MODULES` 或 `OPTIONAL_MODULES` 中声明，并由 [`FrameworkRuntime`](runtime/framework_runtime.gd) 构造注入 |
| **Server 私有实现隔离** | 任意 `servers/*/internal/` 下的私有类 | 严禁跨服务或业务层直接引用，由合规引擎 `R10` 强制拦截 |

- **框架实现层禁 `App.xxx`**：`src/framework/core/` 与 `src/framework/servers/` 内严禁隐式访问 `App.<service>`，强制构造注入。
- **统一三段目录结构**：每个 `servers/<name>/` 根目录放 `base_*.gd` 抽象门面与 `_doc_<name>.md`，公开契约与枚举放 `types/`，私有实现放 `internal/`。

---

## 二、 17 大常驻服务拓扑清单

所有服务主实现类必须声明静态常量 `MODULE_ID`、`REQUIRED_MODULES`、`OPTIONAL_MODULES`，与 [`RuntimeManifest`](runtime/internal/runtime_manifest.gd) 逐项一致：

| 序号 | 服务 ID | 公开门面 | 私有实现 | 强依赖 | 可选依赖 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 01 | `&"env"` | `BaseRuntimeEnvironment` | `RuntimeEnvironment` | `[]` | `[]` |
| 02 | `&"logger"` | `BaseFrameworkLogger` | `FrameworkLogger` | `[]` | `[&"env"]` |
| 03 | `&"clock"` | `BaseClockSystem` | `ClockSystem` | `[]` | `[]` |
| 04 | `&"asset"` | `BaseAssetSystem` | `AssetSystem` | `[]` | `[]` |
| 05 | `&"input"` | `BaseInputSystem` | `InputSystem` | `[]` | `[&"logger"]` |
| 06 | `&"haptic"` | `BaseHapticFeedback` | `HapticFeedback` | `[]` | `[&"input"]` |
| 07 | `&"net"` | `BaseNetworkClient` | `NetworkClient` | `[]` | `[&"logger"]` |
| 08 | `&"patch"` | `BasePatchSystem` | `PatchSystem` | `[&"net"]` | `[&"logger"]` |
| 09 | `&"auth"` | `BaseAuthSystem` | `AuthSystem` | `[]` | `[&"logger", &"clock", &"net"]` |
| 10 | `&"storage"` | `BaseStorageSystem` | `StorageSystem` | `[]` | `[&"logger", &"net"]` |
| 11 | `&"locale"` | `BaseLocalizationSystem` | `LocalizationSystem` | `[]` | `[]` |
| 12 | `&"shader"` | `BaseShaderSystem` | `ShaderSystem` | `[&"asset"]` | `[&"logger"]` |
| 13 | `&"scene"` | `BaseSceneRouter` | `SceneRouter` | `[&"asset"]` | `[&"shader", &"logger"]` |
| 14 | `&"display"` | `BaseDisplaySystem` | `DisplaySystem` | `[]` | `[&"logger"]` |
| 15 | `&"cursor"` | `BaseCursorSystem` | `CursorSystem` | `[]` | `[&"display", &"input", &"logger"]` |
| 16 | `&"audio"` | `BaseAudioSystem` | `AudioSystem` | `[]` | `[&"asset", &"logger"]` |
| 17 | `&"video"` | `BaseVideoPlayer` | `VideoPlayer` | `[]` | `[&"audio", &"logger"]` |

---

## 三、 五项验收标准

1. **依赖可控**：通过 [`FrameworkRuntime`](runtime/framework_runtime.gd) 拓扑校验与自动化合规门禁，零环路、零隐式 `App.xxx`、零反向引用。
2. **生命周期可靠**：严格状态机初始化、启动回滚与逆序停机；并发任务由 [`TaskScope`](core/async/task_scope.gd) 守卫防悬挂。
3. **失败可恢复**：存档具备 `.tmp` / `.bak` 自愈与 [`StorageMigrator`](servers/storage/internal/storage_migrator.gd) 版本迁移链；可失败接口返回 [`Result`](core/types/result.gd) 与 [`FrameworkError`](core/types/framework_error.gd)。
4. **行为可验证**：底层引擎 API 经 Adapter 隔离，支持无头编译与独立自测。
5. **运行可诊断**：`App.get_runtime_diagnostics()` 与 `TaskScope.get_diagnostics()` 输出结构化指标快照。
