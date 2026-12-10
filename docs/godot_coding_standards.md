# Godot 4.7 架构设计与 GDScript 编码规范 (Godot Design & Coding Standards)

> **适用范围**：本 Godot 4.7 游戏工程全量代码与文档，涵盖 `addons/`、`src/framework/`、`src/assets/`、`src/game/` 及 `src/test/`。
> **核心目标**：确立强类型、高内聚、Game 八层单向无环依赖、零悬挂异步与零帧尖峰的工程研发标准。

---

## 一、 核心架构哲学与类型选型

### 1. 全局单向依赖铁律

全工程严格执行自上而下的单向依赖，严禁逆向引用或跨包穿透：

```mermaid
flowchart TD
	Composition["顶层组合根 res://src/game/composition/"]
	GameHost["冷启与通用界面壳 res://src/game/{bootstrap,ui}/"]
	GameBiz["游戏业务层 res://src/game/{router,services,gameplay,scenes,widgets}/"]
	Assets["纯媒体自由分包仓库 res://src/assets/"]
	Runtime["Framework 运行时组合根 res://src/framework/runtime/"]
	Domains["Framework 五大能力分域 platform / content / media / device / systems"]
	Core["Framework 零依赖内核 res://src/framework/core/"]
	AddonsEngine["Addons 与 Godot 4.7 引擎底层"]

	Composition --> GameHost
	Composition --> GameBiz
	GameBiz --> GameHost
	GameBiz --> Assets
	GameHost --> Runtime
	GameBiz --> Runtime
	Assets --> Runtime
	Runtime --> Domains
	Domains --> Core
	Core --> AddonsEngine
```

1. **框架层零业务耦合**：`src/framework/` 严禁引用任何 `src/assets/`、`src/game/` 或 `src/test/` 的脚本、场景或业务资产路径；框架内部遵循 `runtime -> {systems, media, content, device, platform} -> core` 六域单向 DAG。
2. **游戏八层正交隔离**：`src/game/` 二级固定为 `bootstrap / ui / composition / router / services / gameplay / scenes / widgets` 八大纵向职责层，根目录零散落脚本；`bootstrap` 与 `ui` 零具体业务依赖，`composition` 作为全工程唯一顶层组合根显式构造注入业务服务、路由器与跨模块联线，并通过 `SceneRouter.set_scene_injector` 为场景注入最小依赖；局内外通过 `GameplayLaunchSpec` 与 `GameplayExitReport` 纯数据解耦。
3. **私有实现绝对隔离**：`src/game/` 与 `src/test/` 只允许面向模块根公开门面与 `types/` 编程，严禁引用或实例化框架各子模块 `internal/` 与 `runtime/internal/` 私有类。

### 2. Godot 基类选型第一性原理

拒绝万物皆继承 `Node`，按对象生命周期与职责选择最小成本基类：

| 基类类型 | 选型准则与内存调度特征 | 工程典型代表 |
| :--- | :--- | :--- |
| **`RefCounted`** | 纯逻辑、状态仓、门面 API、规则类与参数契约，离开作用域引用归零即释放 | [`Result`](../src/framework/core/result/result.gd)、[`BaseParams`](../src/framework/core/codec/base_params.gd)、[`TaskScope`](../src/framework/core/lifecycle/task_scope.gd)、`PlayerApi`、`SettingsApi` |
| **`Node` / `Control` / `Node3D`** | 必须挂载场景树，驱动帧循环、硬件输入或承载渲染与引擎节点 | [`BaseScene`](../src/framework/content/scene/base_scene.gd)、`BaseView`、`BaseDialog`、`BaseTextureButton` |
| **`Resource`** | 编辑器可视化检视与 `.tres` 磁盘序列化资产 | [`LocaleConfig`](../src/framework/systems/locale/types/locale_config.gd)、[`EnvPreset`](../src/framework/platform/env/types/env_preset.gd)、[`EnvRegistry`](../src/framework/platform/env/types/env_registry.gd)、[`ShaderWarmupConfig`](../src/framework/media/shader/types/shader_warmup_config.gd) |
| **纯静态内核类** | 无状态纯函数与原语，严禁持有可变静态状态或业务引用 | [`core/result/`](../src/framework/core/result/_doc_result.md)、[`core/crypto/`](../src/framework/core/crypto/_doc_crypto.md)、[`core/codec/`](../src/framework/core/codec/_doc_codec.md)、[`platform/io/`](../src/framework/platform/io/_doc_io.md) |

---

## 二、 目录组织与命名规范

### 1. 目录单复数法则

| 目录层级 | 语义定位 | 命名规则 | 标准正例 |
| :--- | :--- | :--- | :--- |
| **顶层源码域** | 架构核心层 | 单数或容器复数 | `src/framework/`、`src/assets/`、`src/game/`、`src/test/` |
| **框架六域与组合根** | 正交技术分层域 | 六大领域加组合根 | `framework/core/`、`framework/platform/`、`framework/content/`、`framework/media/`、`framework/device/`、`framework/systems/`、`framework/runtime/` |
| **核心内核子域** | L0 纯原语能力域 | 8 个单一职责子域 | `core/result/`、`core/logging/`、`core/lifecycle/`、`core/async/`、`core/codec/`、`core/memory/`、`core/crypto/`、`core/math/` |
| **框架能力子系统** | 分域常驻服务域 | 单数 | `content/asset/`、`media/audio/`、`platform/logger/`、`platform/network/` |
| **游戏八大职责层** | 宿主、组合根与业务分层域 | 8 个标准域 | `game/bootstrap/`、`game/ui/`、`game/composition/`、`game/router/`、`game/services/`、`game/gameplay/`、`game/scenes/`、`game/widgets/` |
| **场景包四层闭集** | 单个局外场景垂直包内部 | 4 个标准子层 | `controller/`、`presentation/`、`domain/`、`runtime/` |
| **玩法与服务内部** | 切片内部职能区 | 语义对应单复数 | `contracts/`、`types/`、`configs/`、`steps/`、`tables/`、`defs/`、`stage/`、`rules/`、`hud/`、`native/` |

### 2. 代码标识符命名规范

| 元素类型 | 命名风格 | 规则与工程示例 |
| :--- | :--- | :--- |
| **脚本与场景文件名** | `snake_case` | 与 `class_name` 1:1 对应：`SplashBootFlow` ➔ `splash_boot_flow.gd` |
| **类名** | `PascalCase` | `BootFlow`、`SettingsApi`、`NoticeApi`、`PlayerApi`、`CooldownScheduler` |
| **`Base` 前缀约束** | `Base<Role>` | 仅限抽象基类与服务公开门面，私有 `internal/` 类严禁使用 |
| **枚举与常量** | `PascalCase` / `CONSTANT_CASE` | `enum WindowMode { WINDOWED, FULLSCREEN }`、`const MODULE_ID` |
| **方法与属性** | `snake_case` / `_snake_case` | 内部状态与信号回调统一以 `_` 开头；未用形参带 `_` |
| **信号与回调** | 过去分词 / `_on_<src>_<sig>` | `signal opened`、`signal reward_unlocked` |

### 3. `data/` 与 `model/` 后缀规范

遵循一类一文件原则，按数据生命周期使用标准后缀：

- **`*Entity`**：持久化存档聚合根，继承 [`BaseParams`](../src/framework/core/codec/base_params.gd)，如 `PlayerProfileEntity`、`GameSettingsEntity`。
- **`*Store`**：领域内存状态仓，如 `SettingsStore`、`ProfileStore`。
- **`*State`**：界面与异步流易变活状态，如 `SplashBootState`。
- **`*Data`**：内嵌于实体或状态的子数据结构，如 `DisplaySettingsData`。
- **`*Context`**：多步流程工作台，如 `SplashBootContext`。
- **`*Config` / `*Preset`**：静态只读配置与环境预设，如 [`EnvPreset`](../src/framework/platform/env/types/env_preset.gd)、[`ShaderWarmupConfig`](../src/framework/media/shader/types/shader_warmup_config.gd)。
- **`*Params`**：跨场景路由或弹窗传参包，如 `SplashEnterParams`、`LoadingTransitionParams`。
- **`*Api` / `*Events` / `*Rule`**：模块对外无状态门面、事件定义与纯规则计算类。

### 4. 美术资产分包归属与拓扑

完整资产治理与自由分包结构参见 [`src/assets/_doc_assets.md`](../src/assets/_doc_assets.md)：

- **基础公共资产**：跨模块复用的通用控件贴图、字体、纸张材质与通用 UI 音效集中置于 `src/assets/common/`。
- **专题与自由分包资产**：各场景、章节或玩法资产置于 `src/assets/<bundle>/<媒介容器>/` 下，在 [`res://addressables/groups/`](../addressables/_doc_addressables.md) 中集中配置 `.spck` 分包切片，文件名第 2 段必须与所属资产域目录一致，例如 `src/assets/splash/textures/tex_splash_launch_bg.png`。
- **分包隔离**：`src/framework/`、`src/game/bootstrap/`、`src/game/composition/` 与 `src/game/services/` 禁止静态引用 `src/assets/` 媒体资产；远端按需分包仅允许引用基础包及 `AddressableGroup.dependencies` 显式声明依赖的可达分包资产。

### 5. 本地沙盒持久化与缓存规范

完整沙盒规范参见 [`src/framework/platform/storage/_doc_storage.md`](../src/framework/platform/storage/_doc_storage.md)：

- `src/game/` 严禁出现裸 `"user://..."` 字符串字面量；
- 仅允许 `src/game/services/<slice>/*_entity.gd` 持久化类通过 [`StorageItem.for_config`](../src/framework/platform/storage/types/storage_item.gd#L52) 或 [`StorageItem.for_save`](../src/framework/platform/storage/types/storage_item.gd#L71) 构造存储项，且 `STORAGE_DOMAIN` 对齐所属服务切片名。

---

## 三、 GDScript 脚本内部结构与排版规范 (Script Structure & Formatting)

### 1. 单文件标准声明顺序

每个 `.gd` 文件内部必须严格遵循自上而下的标准结构，并使用 `#region` / `#endregion` 组织逻辑区块：

```gdscript
@abstract # (可选：仅抽象基类或门面契约使用 @abstract / @tool)
class_name ExampleSystem
extends Node

## 一句话概述该类的核心定位（Module / Role Summary）。[br]
##
## [b]核心职责：[/b][br]
## 1. 职责一说明；[br]
## 2. 职责二说明。

#region Signals & Enums
signal state_changed(new_state: int, old_state: int)

enum State {
	IDLE = 0,
	RUNNING = 1,
}
#endregion

#region Module Dependency Manifest (仅 Framework 模块主实现类声明)
const MODULE_ID: StringName = &"example"
const REQUIRED_MODULES: Array[StringName] = [&"asset"]
const OPTIONAL_MODULES: Array[StringName] = [&"logger"]
#endregion

#region Constants & Exports
const _MAX_RETRY_COUNT: int = 3

@export_group("Configuration")
@export var auto_start: bool = true
#endregion

#region Public Properties & Private State
var current_state: int = State.IDLE

var _asset_system: BaseAssetSystem = null
var _logger: BaseFrameworkLogger = null
var _is_disposed: bool = false

@onready var _content_root: Control = $UI/ContentRoot
#endregion


#region Lifecycle
func _init(asset_system: BaseAssetSystem = null, logger: BaseFrameworkLogger = null) -> void:
	_asset_system = asset_system
	_logger = logger


func _ready() -> void:
	pass


func _exit_tree() -> void:
	pass


func initialize() -> Result:
	return Result.ok()


func dispose() -> void:
	_is_disposed = true
#endregion


#region Public API
## 对外公开方法必须包含 ## 文档注释与完整静态类型签名。
func execute_action(action_id: StringName, timeout_sec: float = 5.0) -> Result:
	if action_id.is_empty():
		return Result.err_code("Example.InvalidParam", "action_id cannot be empty.")
	return Result.ok()
#endregion


#region Internal Helpers & Signal Handlers
func _log_info(msg: String) -> void:
	if _logger != null:
		_logger.info("Example", msg)
	else:
		RawLog.write(LogLevel.INFO, "Example", msg)
#endregion
```

### 2. 代码格式与空白字符约定

- **缩进**：统一使用 **Tab（制表符）** 缩进，严禁混用空格缩进。
- **空行间距**：顶层函数（`func`）与函数之间、以及主要 `#region` 区块之间统一保留 **2 个空行**；属性组与内部代码块之间保留 **1 个空行**。
- **行宽与多行拆行**：单行建议不超过 `110` 字符；多参数函数声明或长参数调用按每行一参拆行，右括号 `)` 与首行对齐；链式 Builder 调用（如 `VideoPlayOptions`、`SpineController`、`StorageItem`）使用行尾 `\` 缩进对齐。
- **早返回守卫（Guard Clauses）**：优先在函数开头校验非法参数、空引用或非就绪状态并立即 `return`，将核心逻辑保持在最浅缩进层级（嵌套深度原则上不超过 3 层）。

---

## 四、 强类型与现代 GDScript 4.7 语法规范 (Static Typing & Modern Syntax)

### 1. 100% 静态类型注解铁律

全项目启用 Godot Headless 全量脚本静态编译校验（[check_syntax.gd](../.agents/skills/framework-aware/scripts/check_syntax.gd)），任何类型推断歧义或未声明类型的签名均被视为不合规：

1. **函数签名全显式**：所有函数的每个参数及返回值必须显式标注类型（无返回值必须写 `-> void`，返回动态值必须写 `-> Variant`）。
2. **安全处理 `Variant` 解包**：
   - 从 `Result.value`、`Dictionary.get()`、`Array` 索引、`PackedScene.instantiate()` 取值时，**严禁**直接使用 `:=` 触发 `Variant` 隐式推导告警；
   - 必须显式声明目标类型并配合 `as` 安全强转或值转换函数：
	 ```gdscript
	 # 错误：res.value 是 Variant，直接 := 会丢失静态类型保障或触发编译器警告
	 var tex := res.value

	 # 正确：显式声明类型 + as 转换
	 var tex: Texture2D = res.value as Texture2D
	 var count: int = int(dict.get("count", 0))
	 var ratio: float = clampf(float(dict.get("ratio", 1.0)), 0.0, 1.0)
	 ```
3. **强类型集合优先**：凡元素类型同质的数组，必须声明为 `Array[T]`（如 `Array[StringName]`、`Array[InputChord]`、`Array[SplashBootStep]`）或紧凑内存数组 `PackedStringArray` / `PackedByteArray` / `PackedInt32Array`。

### 2. 高频标识符强制使用 `StringName` (`&"..."`)

- 在 Godot 4 中，`StringName` 在引擎底层维护全局唯一字符串拘留池（String Interning），比较复杂度为 $O(1)$ 指针比对。
- **强制使用 `&"..."` 的场景**：
  1. 输入动作名：`App.input.is_action_just_pressed(&"ultimate")`、`App.input.get_vector(&"move_left", &"move_right", &"move_up", &"move_down")`；
  2. 模块 ID 与依赖清单：`const MODULE_ID: StringName = &"storage"`；
  3. 领域事件名：`EventBus.emit(ProfileEvents.EVENT_PROFILE_UPDATED, payload)`（其中常量定义为 `const EVENT_PROFILE_UPDATED: StringName = &"profile:updated"`）；
  4. 缓存槽位与存储 Key：`BudgetCache.read(&"key")`、`StorageItem.new(PlayerProfileEntity.STORAGE_KEY, ...)`；
  5. 音频总线名称：`&"Master"`、`&"BGM"`、`&"SFX"`。

### 3. 原生 `@abstract` 契约与编译期警告治理

- 框架公开门面基类（`Base*`）与抽象契约基类（`GameCommand`、`SplashBootStep`、`StorageDriver`、`VideoPlayerAdapter`）统一使用 Godot 4.7 原生 `@abstract` 类注解与 `@abstract func` 抽象方法声明，由编译器强制保障派生类实现完整契约。
- 严禁全局关闭 GDScript 警告；仅当框架事件总线等特殊设计存在“本文件声明信号、外部文件触发 `emit`”时，才允许精准添加 `@warning_ignore("unused_signal")`。

### 4. 全局类引用：`class_name` 直呼，禁止冗余 `preload` 别名

- 凡已声明 `class_name` 的脚本如 `FileIO`、`SandboxFS`、`CryptoCipher`、`Result`、`BaseParams`，**一律直接使用全局类名**引用其静态方法、常量与类型：`CryptoCipher.decrypt_bytes(...)`。
- **严禁**再写 `const _CryptoCipher = preload("res://src/framework/core/crypto/crypto_cipher.gd")` 这类路径别名：它与全局名指向同一个 `GDScript` 类对象，却会造成同一文件两种引用风格混用、路径硬编码导致移动文件即断链。
- 若新建 `class_name` 后 Headless 校验报 `Identifier "Xxx" not declared`，原因是全局类缓存未刷新：运行 `check_compliance.py`（内置缓存同步）或执行一次 `godot --headless --editor --quit`，**而不是**用 `preload` 绕过。
- `preload` 脚本别名仅允许用于**未声明 `class_name`** 的脚本（如 `addons/` 插件内部类，刻意不污染全局命名空间）。

---

## 五、 通信解耦与依赖注入铁律 (Communication & Dependency Injection)

### 1. 三级通信边界

| 通信方向 | 唯一合法手段 | 规范说明与对比 |
| :--- | :--- | :--- |
| **父节点 ➔ 子节点** | **直接调用公开方法或属性** | 持有子节点 `%UniqueName` 或顶层视图引用并直接调用渲染方法 |
| **子节点 ➔ 父节点** | **发射强类型 `signal`** | 子控件与 `View` 仅向外发射过去分词信号，严禁调用父节点方法或访问存储网络门面 |
| **跨业务服务** | **`game/composition/` 集中联线 + `EventBus` + `GameRouter`** | 平级 `game/services/<slice>/` 保持零直接互引；跨服务事件联动统一收口于 `CrossDomainWiring`，局内外切场走 `GameRouter` |

### 2. 显式依赖注入与服务定位器

- **业务与测试层**：`src/game/` 与 `src/test/` 通过全局门面 `App.<service>` 调用 17 大核心系统能力；业务服务与路由器在 `game/composition/` 中显式构造注入，`.tscn` 场景由 `SceneRouter.set_scene_injector` 前置注入最小依赖。
- **框架层内部**：`src/framework/` 下除 `runtime/` 外的六大领域内部严禁调用 `App.xxx`，依赖通过 [`FrameworkRuntime`](../src/framework/runtime/framework_runtime.gd) 构造注入并在 [`RuntimeServiceHost`](../src/framework/runtime/internal/runtime_service_host.gd) 校验拓扑。

---

## 六、 Game 八层架构与反上帝类规范

游戏工程划分为 `addons` ➔ [`src/framework/`](../src/framework/_doc_framework.md) ➔ [`src/game/`](../src/game/_doc_game.md) 与 [`src/assets/`](../src/assets/_doc_assets.md)，配合最小权限注入与行数熔断控制复杂度：

| 物理域 | 继承基类 | 允许职责 | 禁止事项 |
| :--- | :--- | :--- | :--- |
| **`game/services/*/` & `scenes/*/domain/`** | [`BaseGameService`](../src/game/services/contracts/base_game_service.gd) / `RefCounted` / `BaseParams` | 有状态业务服务、持久化实体、只读快照与零 I/O 纯领域算法 | 严禁继承或实例化任何 `Node`、严禁 `.tscn` 或媒体资产引用；`domain/` 严禁触碰 `App.*` 与 `EventBus` |
| **控制层入口与子控制器** | [`BaseScene`](../src/framework/content/scene/base_scene.gd) / [`BaseGameplayStage`](../src/game/gameplay/core/base_gameplay_stage.gd) / `RefCounted` | 根壳有效行 `≤ 140`：通过前置 `inject` 接收服务、协调 `presentation / domain / runtime` | 严禁在 `controller/` 或 `runtime/` 内放置 `.tscn` 预制体 |
| **`presentation/`、`widgets/` & `hud/`** | `Control` / `Node2D` / `Node3D` | 局部预制体 `.tscn + .gd` 成对内聚、视觉排版、动效与向外发信号 | 严禁直调 `App.storage`、`App.net`、`App.auth`、`controller/`、`runtime/`、`GameRouter` 或具体业务服务 |

### 场景与通用控件规范

1. **场景包四层内聚**：局外场景置于 `src/game/scenes/<scene>/`，顶层入口 `<scene>_scene.tscn` 与 `<scene>_scene.gd` 同处场景包根目录；子面板预制体与表现脚本在 `presentation/` 内就近成对存放，按需配 `controller/`、`domain/` 与 `runtime/`，严禁拆分平行的 `prefabs/` 或 `scenes/` 资产夹。
2. **顶层场景路由**：业务层导航与进退局分包挂载统一走 [`GameRouter`](../src/game/router/game_router.gd)，严禁兄弟场景跨包直连。
3. **场景内 UI 根节点**：名称固定 `UI`，按视图边界封装独立渲染逻辑。
4. **模态弹窗**：弹窗继承 [`BaseModalView`](../src/game/ui/base_modal_view.gd) 并经 [`UIHost`](../src/game/ui/ui_host.gd) 压栈挂载至 `DisplaySystem.Layer.POPUP`。

---

## 七、 异步并发、内存安全与错误处理规范 (Async, Memory Safety & Error Handling)

### 1. 可失败操作统一返回 `Result`

凡涉及磁盘读写、网络请求、资源加载、键位录制、存档迁移等可能失败的操作，**必须返回 [`Result`](../src/framework/core/result/result.gd)**，错误码遵循 `"{Module}.{Reason}"` 标准格式：

```gdscript
# 构造标准错误或携带上下文的可重试错误
if not FileIO.file_exists(save_path):
	return Result.err_code(StorageError.NOT_FOUND, "Save file not found: %s" % save_path)

# 调用方必须显式检查 is_err()，严禁静默吞没错误
var res := await App.storage.read_async(PlayerProfileEntity.storage_item())
if res.is_err():
	App.logger.error("Profile", "[%s] 加载档案失败: %s" % [res.error_code(), res.error_message()])
	return
```

### 2. 异步任务生命周期绑定 (`TaskScope` 防 UAF 铁律)

Godot 4 的 `await` 协程在等待期间若宿主节点被销毁（如玩家快速切走场景或关闭弹窗），协程恢复后继续访问节点成员会直接引发 **Use-After-Free (`previously freed instance`) 崩溃**。全工程强制执行以下防护准则：

1. **在 `BaseScene` / `BaseView` / `BaseDialog` 内部**：
   - 执行受保护的异步任务、并发收集（`gather`）、竞态抢占（`race`）或延时等待（`sleep`）时，统一使用宿主自带的 `task_scope`（[`TaskScope`](../src/framework/core/lifecycle/task_scope.gd)）；
   - 发起网络请求时传入 `task_scope.get_token()`（[`CancellationToken`](../src/framework/core/async/cancellation_token.gd)），界面关闭或场景退栈时自动中止传输并拦截过期回调。
2. **在普通 `Node` 内部延时等待**：
   - 统一使用静态守卫方法 `if (await TaskScope.wait(self, 0.5)).is_err(): return`，**严禁**裸写 `await get_tree().create_timer(0.5).timeout` 后不检查实例有效性直接操作节点。

```gdscript
# 黄金范式：绑定 BaseScene / BaseView 的 task_scope 并发加载与网络请求
func _on_enter(_params: BaseParams = null) -> void:
	var batch_res := await task_scope.gather([
		func(_token: CancellationToken) -> Result:
			return await App.asset.load("res://src/assets/lobby/textures/tex_lobby_banner.png"),
		func(token: CancellationToken) -> Result:
			return await App.net.http_get_async("/v1/season/info", {}, PackedStringArray(), token),
	], 8.0)

	if batch_res.is_err():
		# 若等待期间场景已退出，batch_res.error_code() == "Async.Cancelled"，安全短路退出！
		return
```

### 3. `RefCounted` 循环引用与信号泄漏防护

1. **状态监听显式解绑**：根装配器在连接状态对象信号后，必须在 `_on_exit()` 中断开连接；自定义 `RefCounted` 辅助类持有节点引用时须提供 `dispose()`。
2. **全局 `EventBus` 订阅优先使用 `on_scoped`**：在任何 `Node` 子类中订阅动态领域事件，一律使用 `EventBus.on_scoped(ProfileEvents.EVENT_PROFILE_UPDATED, self, _on_xxx)`，确保节点退树时自动注销回调。
3. **底层基建持有宿主节点使用 `instance_id`**：长生命周期辅助对象如 [`TaskScope`](../src/framework/core/lifecycle/task_scope.gd) 引用宿主 `Node` 时，内部仅存储 `host.get_instance_id()` 并通过 `instance_from_id()` 动态还原，从根源斩断引用环路。

---

## 八、 性能预算与防卡顿红线

针对高帧率实时交互游戏在同屏多实体并发、密集物理/特效与高频视听反馈下的性能要求，编码时必须遵守以下 5 条硬性性能红线：

1. **热路径同步直通**：
   - 高频触发的音效播放 `App.audio.play_sfx()` 与已预热贴图读取 `App.asset.get_cached()` 必须走同步内存缓存直通，**零 `await` 协程状态机分配、零帧延迟**。
2. **帧循环内零开方与零堆分配**：
   - 在 `_process` / `_physics_process` 距离探测、交互范围、圆环与扇形判定中，统一调用 [`SpatialMath`](../src/framework/core/math/spatial_math.gd) 的 `is_within_radius`、`is_within_ring`、`is_within_cone`，内部全链路采用平方距离与点积平方比较，杜绝高频 `sqrt` 与 `atan2` 开销。
3. **高频资源缓存与着色器预热**：
   - 严禁在运行热帧内直接执行未预热的着色器编译与高频重复磁盘加载；加载期经由 [`ShaderSystem`](../src/framework/media/shader/shader_system.gd) 与 `App.asset` 完成预热，运行期经由 [`BudgetCache`](../src/framework/core/memory/budget_cache.gd) 控制内存水位。
4. **高频音效与震动防爆节流**：
   - 音效统一经由 `App.audio.play_sfx()`，内置 16 通道空闲优先声道池与 `30ms` 同音限频；
   - 触觉反馈统一经由 `App.haptic.light() / medium() / heavy()`，内置 `25ms` 高频节流窗与高优先级防打断保护。
5. **显示与渲染管线幂等短路**：
   - 切换窗口模式、分辨率、VSync、MSAA 抗锯齿统一调用 `App.display` 或 `SettingsApi`，底层内置当前状态比对短路，严禁直接裸调 `DisplayServer.window_set_mode`。

---

## 九、 日志、文档注释与自动化质量门禁

### 1. 日志输出规范

- `src/` 全源码域中严禁残留原生 `print()`。
- 统一走 `App.logger`，敏感凭据严禁明文打入日志。

### 2. GDScript `##` 文档注释规范

- 所有公开类、全局常量、核心变量与方法使用 `##` 编写文档注释。

### 3. 提交前自动化合规与编译门禁

```bash
python3 .agents/skills/framework-aware/scripts/check_compliance.py
```

门禁脚本自动核验 `R01 ~ R21` 全量架构合规、方案 C 框架三层单向防火墙与 Godot Headless 静态类型编译检查。
