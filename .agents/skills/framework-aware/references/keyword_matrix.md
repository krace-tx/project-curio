# Skill Wiki · 框架感知关键词检索矩阵

> **Wiki 定位**：Agent 编码前的首要检索索引，所有路径由 `R20` 自动核验真实存在。

---

## 核心路由映射表

| 意图分类 | 触发关键词 | 必须查阅文档 | 核心约束与重点确认项 |
| :--- | :--- | :--- | :--- |
| **Framework 三层总纲与治理** | framework、core、servers、runtime、internal、依赖拓扑、新建服务 | `src/framework/_doc_framework.md`<br>`src/framework/_doc_module_standard.md`<br>`src/framework/core/_doc_core.md`<br>`src/framework/servers/_doc_servers.md`<br>`src/framework/runtime/_doc_runtime.md` | 严守单向三层依赖 `runtime -> servers -> core`；`servers/` 统一 `base_*.gd` + `types/` + `internal/`；严禁外部穿透 `internal/`。 |
| **App 宿主中枢与 Assets/Features 扩展层** | app、boot、settings、account、session、ui、features、core、lobby、meta、gameplay、content、assets | `src/app/_doc_app.md`<br>`src/app/boot/_doc_boot.md`<br>`src/app/settings/_doc_settings.md`<br>`src/app/account/_doc_account.md`<br>`src/app/session/_doc_session.md`<br>`src/app/ui/_doc_ui.md`<br>`src/assets/_doc_assets.md`<br>`src/features/_doc_features.md`<br>`src/features/core/_doc_core.md`<br>`src/features/lobby/_doc_lobby.md`<br>`src/features/meta/_doc_meta.md`<br>`src/features/gameplay/_doc_gameplay.md`<br>`src/features/content/_doc_content.md` | `app` 固定五大宿主域；`features` 二级固定五大业务域，跨模块仅经 `api/` 交互，局内外经 `app/session` 解耦。 |
| **底层契约与值域原语** | Result、FrameworkError、LogLevel、RawLog、FocusPausePolicy、Uuid、Version、TimeFormat | `src/framework/core/types/_doc_types.md` | 零向上依赖，可失败操作统一返回 `Result` 与 `FrameworkError`。 |
| **异步取消与冷却调度** | TaskScope、CancellationToken、CooldownScheduler、防 UAF | `src/framework/core/async/_doc_async.md` | 节点内并发与延时统一绑定 `TaskScope`，高频动作节流使用 `CooldownScheduler`。 |
| **参数契约与四位一体编解码** | BaseParams、ResourceCodec、ScriptSchemaRegistry、VariantCodec、ImageCodec、ZstdCodec、JSON 序列化 | `src/framework/core/codec/_doc_codec.md` | 统一收口于 `src/framework/core/codec/`，覆盖对象、变体、图像与 ZSTD 压缩帧。 |
| **沙盒文件系统与密码学** | SandboxFS、FileIO、CryptoDigest、CryptoCipher、user://、AES-256、SHA-256 | `src/framework/core/io/_doc_io.md` | 文件读写走 `FileIO`，目录树与 `.spck` 实体化独占收口于 `SandboxFS`，严禁外部裸调 `DirAccess`。 |
| **缓存、内存计量、节点树与空间数学** | BudgetCache、MemoryMeter、NodeTree、SpatialMath、LRU、Pin | `src/framework/core/object/_doc_object.md` | 预算缓存与 `O(1)` 字节计量配套，节点挂载走 `NodeTree`，零开方几何走 `SpatialMath`。 |
| **运行时聚合根与原生扩展校验** | App.xxx、EventBus、FrameworkRuntime、NativeExtGuard、godot_cpp_ext | `src/framework/runtime/_doc_runtime.md`<br>`src/framework/runtime/autoload/_doc_autoload.md`<br>`addons/godot_cpp_ext/_doc_godot_cpp_ext.md`<br>`addons/godot_cpp_ext/_doc_godot_cpp_bridge.md` | `FrameworkRuntime` 唯一装配 17 大服务；C++ 源码仅放模块 `native/` 目录。 |
| **场景系统与着色器预热** | 场景切换、BaseScene、App.scene、App.shader | `src/framework/servers/scene/_doc_scene.md`<br>`src/framework/servers/shader/_doc_shader.md` | 主场景继承 `BaseScene`；着色器分片预热走 `App.shader`。 |
| **显示画布与自定义光标** | 窗口模式、安全区、BaseView、App.display、App.cursor | `src/framework/servers/display/_doc_display.md`<br>`src/framework/servers/cursor/_doc_cursor.md` | 通过 `App.display` 与 `App.cursor` 管理画布与指针，框架层零业务弹窗。 |
| **网络、热更新与身份认证** | App.net、App.patch、App.auth、HTTP、热更新 | `src/framework/servers/network/_doc_network.md`<br>`src/framework/servers/patch/_doc_patch.md`<br>`src/framework/servers/auth/_doc_auth.md` | 网络走 `App.net`；分包热更走 `App.patch`；鉴权走 `App.auth`。 |
| **持久化存储与本地沙盒** | App.storage、StorageItem、for_config、for_save、STORAGE_DOMAIN | `src/framework/servers/storage/_doc_storage.md` | 统一走 `App.storage`，业务层零裸 `"user://"` 字面量。 |
| **资源、音频、视频、多语言与日志** | App.asset、App.audio、App.video、App.locale、App.logger | `src/framework/servers/asset/_doc_asset.md`<br>`src/framework/servers/audio/_doc_audio.md`<br>`src/framework/servers/video/_doc_video.md`<br>`src/framework/servers/locale/_doc_locale.md`<br>`src/framework/servers/logger/_doc_logger.md` | 严禁裸调 `AudioServer` 或原生 `print()`；视频资产归 `assets/videos/`。 |
| **输入、触觉、环境与权威时钟** | App.input、App.haptic、App.env、App.clock | `src/framework/servers/input/_doc_input.md`<br>`src/framework/servers/haptic/_doc_haptic.md`<br>`src/framework/servers/env/_doc_env.md`<br>`src/framework/servers/clock/_doc_clock.md` | 严禁裸调 `InputMap.action_erase_events()`；权威时间读取 `App.clock`。 |
| **状态机与行为树插件** | FlowGraph、FSM、HFSM、BT | `addons/flow_graph/runtime/fsm/_doc_fsm.md`<br>`addons/flow_graph/runtime/bt/_doc_bt.md`<br>`addons/flow_graph/editor/codec/_doc_codec.md`<br>`addons/flow_graph/runtime/debug/_doc_debug.md`<br>`addons/flow_graph/README.md` | 复用零依赖插件，严禁插件反向引用 `src/`。 |
| **测试、编码规范与发版打包** | 编码规范、静态类型、SteamPipe、spck、测试 | `docs/godot_coding_standards.md`<br>`src/test/_doc_test.md`<br>`addons/build_isolation/_doc_build_isolation.md`<br>`addons/steam_publisher/_doc_steam_publisher.md`<br>`addons/shield_exporter/_doc_shield_exporter.md`<br>`docs/deployment/_doc_desktop_packaging.md`<br>`docs/deployment/_doc_shield_packaging.md` | 遵守 100% 静态类型注解、`R01 ~ R21` 合规门禁与 `.spck` 防枚举规范。 |
