# 框架架构红线

## 1. Framework 六域单向依赖
- **依赖顺序**：`core` <- `{platform, device}` <- `content` <- `{systems, media}` <- `runtime`；`systems` 与 `platform / media / device` 正交。
- **纯净边界**：`src/framework/` 与通用 `addons/` 零 `assets / game / test` 路径、零项目名、零业务弹窗。
- **显式注入**：六大领域内严禁引用 `runtime/` 或访问 `App.xxx`，跨服务依赖由 `FrameworkRuntime` 构造注入。
- **按需抽象门面**：仅 `logger / asset / input / net / patch / storage` 保留 `@abstract Base*` 抽象契约；其余 11 个单实现叶节点子系统直接暴露模块根主类；任何 `internal/` 私有类严禁被外部引用。
- **内核纯度**：`core/` 限定 `result / logging / lifecycle / async / codec / memory / crypto / math` 八子域，禁 `utils / types / object / io` 杂物袋与 `*Utils / *Helper / *Ops` 后缀。
- **类名直呼**：已声明 `class_name` 的脚本直呼类名，禁用 `preload` 冗余别名。

## 2. Game 八层单向架构与 Addressables 四象限分包
- **顶层组合根与业务八层边界**：工程业务侧锁定 `src/assets/` + `src/game/{bootstrap,ui,composition,router,services,gameplay,scenes,widgets}`；`bootstrap/` 与 `ui/` 零具体业务依赖；`composition/` 作为唯一顶层组合根显式构造注入 `services/` 与 `router/`，并通过 `SceneRouter.set_scene_injector` 为场景按需注入最小依赖；`src/game/` 根目录零散落脚本且同级其余各层严禁反向引用 `bootstrap/` 或 `composition/`。
- **服务纯度与零横切**：`src/game/services/` 与 `src/game/scenes/*/domain/` 零 `Node` 继承、零 `.tscn`；`domain/` 与纯算法脚本严禁触碰 `App` 与 `EventBus`；跨服务事件联动集中收口于 `src/game/composition/cross_domain_wiring.gd`。
- **场景包四层单向内聚**：`src/game/scenes/<scene>/` 根部放置唯一入口 `<scene>_scene.tscn` 与 `<scene>_scene.gd`，内部仅允许 `controller / presentation / domain / runtime` 四层；子面板 `.tscn` 与脚本在 `presentation/` 就近成对存放，禁止建独立 `prefabs/` 或嵌套 `scenes/` 目录；依赖遵循 `controller -> {presentation, runtime, domain} -> domain`。
- **零配置污染**：媒体资产归集于 `src/assets/`，`src/` 全域严禁出现 `pack.json` 或 `mod.json`。
- **四象限分包**：在 `res://addressables/groups/*.tres` 中按 `Local / Remote × Scripts / Assets` 集中声明并编译出 `slice_plan.json` 与 `runtime_catalog.json`；局内可插拔玩法自包含于 `src/game/gameplay/<mode_id>/`，仅经 `GameplayLaunchSpec` 与 `GameplayExitReport` 同局外纯数据交接。
- **沙盒持久化**：`src/game/` 零裸 `"user://"` 字面量，仅 `src/game/services/<slice>/*_entity.gd` 通过 `StorageItem.for_config` / `for_save` 声明存储项。
