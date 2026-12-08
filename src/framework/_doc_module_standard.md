# Framework 服务标准与工程治理规范

> 本规范是 `src/framework/` 下六大领域层与顶层 `runtime/` 组合根的最高治理标准。

## 一、 六域依赖分级与门面契约规范

| 依赖等级 | 合法范围 | 访问规则 |
| :--- | :--- | :--- |
| **Core 纯原语底座** | [`Result`](core/result/result.gd)、[`FrameworkError`](core/result/framework_error.gd)、[`BaseFrameworkLogger`](core/logging/base_framework_logger.gd)、[`TaskScope`](core/lifecycle/task_scope.gd)、[`BudgetCache`](core/memory/budget_cache.gd)、[`BaseParams`](core/codec/base_params.gd) | 允许全部上层分域与 `runtime/` 直接引用；`core/` 严禁反向引用任何上层分域 |
| **分域单向依赖** | `platform -> core`、`device -> core`、`content -> {core, platform}`、`systems -> {core, content}`、`media -> {core, platform, content}` | 跨子系统依赖仅允许面向模块根目录公开门面或 `types/`，由合规引擎 `R17` 静态校验 |
| **私有实现绝对隔离** | 任意子模块 `internal/` 目录下的私有类 | 严禁跨子模块或业务层直接引用，仅允许所属模块或 `runtime/` 组合根访问 |

- **六域禁 `App.xxx`**：六大领域内严禁隐式访问 `App.<service>`，强制显式构造注入。
- **按需抽象门面原则**：仅在承担多方跨领域依赖注入断环的子系统保留 `@abstract Base*` 契约类；单一实现叶节点子系统直接将具体主门面置于模块根目录，内部协作类仍置于 `internal/` 隔离。

## 二、 17 大常驻服务拓扑清单

所有常驻服务主类必须声明静态常量 `MODULE_ID`、`REQUIRED_MODULES`、`OPTIONAL_MODULES`，与 [`RuntimeManifest`](runtime/internal/runtime_manifest.gd) 逐项一致：

| 序号 | 所属分域 | 服务 ID | 公开门面 | 实例实现类 | 强依赖 | 可选依赖 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 01 | `platform` | `&"env"` | `RuntimeEnvironment` | `RuntimeEnvironment` | `[]` | `[]` |
| 02 | `platform` | `&"logger"` | `BaseFrameworkLogger` | `FrameworkLogger` | `[]` | `[&"env"]` |
| 03 | `systems` | `&"clock"` | `ClockSystem` | `ClockSystem` | `[]` | `[]` |
| 04 | `content` | `&"asset"` | `BaseAssetSystem` | `AssetSystem` | `[]` | `[]` |
| 05 | `device` | `&"input"` | `BaseInputSystem` | `InputSystem` | `[]` | `[&"logger"]` |
| 06 | `device` | `&"haptic"` | `HapticFeedback` | `HapticFeedback` | `[]` | `[&"input"]` |
| 07 | `platform` | `&"net"` | `BaseNetworkClient` | `NetworkClient` | `[]` | `[&"logger"]` |
| 08 | `content` | `&"patch"` | `BasePatchSystem` | `PatchSystem` | `[&"net"]` | `[&"logger"]` |
| 09 | `platform` | `&"auth"` | `AuthSystem` | `AuthSystem` | `[]` | `[&"logger", &"net"]` |
| 10 | `platform` | `&"storage"` | `BaseStorageSystem` | `StorageSystem` | `[]` | `[&"logger", &"net"]` |
| 11 | `systems` | `&"locale"` | `LocalizationSystem` | `LocalizationSystem` | `[]` | `[]` |
| 12 | `media` | `&"shader"` | `ShaderSystem` | `ShaderSystem` | `[&"asset"]` | `[&"logger"]` |
| 13 | `content` | `&"scene"` | `SceneRouter` | `SceneRouter` | `[&"asset"]` | `[&"logger"]` |
| 14 | `device` | `&"display"` | `DisplaySystem` | `DisplaySystem` | `[]` | `[&"logger"]` |
| 15 | `device` | `&"cursor"` | `CursorSystem` | `CursorSystem` | `[]` | `[&"display", &"input", &"logger"]` |
| 16 | `media` | `&"audio"` | `AudioSystem` | `AudioSystem` | `[]` | `[&"asset", &"logger"]` |
| 17 | `media` | `&"video"` | `VideoPlayer` | `VideoPlayer` | `[]` | `[&"audio", &"logger"]` |
