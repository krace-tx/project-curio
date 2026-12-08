# 框架架构红线

## 1. Framework 六域单向依赖
- **依赖顺序**：`core` <- `{platform, device}` <- `content` <- `{systems, media}` <- `runtime`；`systems` 与 `platform / media / device` 正交。
- **纯净边界**：`src/framework/` 与通用 `addons/` 零 `app / assets / features / test` 路径、零项目名、零业务弹窗。
- **显式注入**：六大领域内严禁引用 `runtime/` 或访问 `App.xxx`，跨服务依赖由 `FrameworkRuntime` 构造注入。
- **按需抽象门面**：仅 `logger / asset / input / net / patch / storage` 保留 `@abstract Base*` 抽象契约；其余 11 个单实现叶节点子系统直接暴露模块根主类；任何 `internal/` 私有类严禁被外部引用。
- **内核纯度**：`core/` 限定 `result / logging / lifecycle / async / codec / memory / crypto / math` 八子域，禁 `utils / types / object / io` 杂物袋与 `*Utils / *Helper / *Ops` 后缀。
- **类名直呼**：已声明 `class_name` 的脚本直呼类名，禁用 `preload` 冗余别名。

## 2. 业务分层与 Addressables 四象限分包
- **3+1 目录边界**：业务层锁定 `src/app/` + `src/assets/` + `src/features/`；`src/features/core/` 零兄弟业务依赖；跨业务模块仅经目标模块 `api/` 交互。
- **零配置污染**：媒体资产归集于 `src/assets/`，`src/` 全域严禁出现 `pack.json` 或 `mod.json`。
- **四象限分包**：在 `res://addressables/groups/*.tres` 中按 `Local / Remote × Scripts / Assets` 集中声明并编译出 `slice_plan.json` 与 `runtime_catalog.json`；纯资源混杂目录采用 `!.gd,!.gdc` 排除脚本，支持运行期热卸载。
- **沙盒持久化**：`src/app/` 与 `src/features/` 零裸 `"user://"` 字面量，仅 `data/*_entity.gd` 通过 `StorageItem.for_config` / `for_save` 声明存储项。
