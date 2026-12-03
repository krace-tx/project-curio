# Skill Wiki · 框架架构设计铁律与开发规范

> **Wiki 定位**：提炼工程框架与业务层的核心架构约束及 GDScript 编码红线，对应 `check_compliance.py` 的 **R01 ~ R21** 自动化门禁。

---

## 1. Framework 三层单向依赖铁律

```text
src/app/ & src/assets/ & src/features/ & src/test/
          ↓  仅访问 App.<service>、EventBus、Base* 公开门面与 core/ 公开契约
src/framework/
  ├── runtime/   [L2 唯一组合根：autoload / FrameworkRuntime / NativeExtGuard / types / internal]
  ├── servers/   [L1 17 大常驻服务：base_*.gd + types/ + internal/，严禁访问 App.xxx]
  └── core/      [L0 零向上依赖内核：types / async / codec / io / object]
          ↓
addons/ & Godot 4.7 Engine
```

### 核心依赖与结构红线
1. **框架层零业务与资产耦合**：`src/framework/` 与通用 `addons/` 不得引用任何 `bootstrap`、`assets`、`features` 或 `test` 路径，严禁具体项目名或业务弹窗。
2. **三层单向不可逆**：`core/` 严禁引用 `servers/` 或 `runtime/`；`servers/` 严禁引用 `runtime/` 或访问 `App.xxx`；跨服务依赖必须通过构造 DI 注入 `Base*` 抽象门面。
3. **私有实现绝对隔离**：业务层、测试层与跨服务代码严禁引用或实例化任何 `internal/` 目录下的实现类、Driver 或 Adapter。
4. **内核五域无杂物袋**：`src/framework/core/` 仅允许 `types / async / codec / io / object` 五个高内聚目录，禁止 `core/utils/`、单文件分类壳或 `infra/`、`util/`、`contracts/`、`impl/` 废弃目录名。
5. **内核角色命名文法**：`Base*` 仅用于抽象门面与可继承基类；`core/` 统一使用值域原语、`*Codec` / `*Format`、机制角色名与单轴 I/O 安全名，严禁新增 `*Utils`、`*Helper`、`*Ops` 后缀；C++ 源码目录保留名固定为 `native/`。
6. **全局类直呼**：已声明 `class_name` 的脚本直呼类名，严禁 `preload` 冗余别名。

---

## 2. 业务层与分包隔离规范

- 运行时媒体资产统一归集在 `src/assets/`（`common/` 与专题 `<bundle>/`），可在任意子包按需放置 `pack.json` 灵活切片 `.spck`。
- 业务层存在时锁定 `src/app/` + `src/assets/` + `src/features/`；纯框架开发态允许仅存在 `src/framework/` 与 `src/test/`。
- `src/features/core/` 仅承载跨全游基础值类型与通用公式，严禁依赖任何兄弟业务模块；各业务模块通过自身 `api/` 子目录对外暴露唯一契约，且 `api/` 内仅允许调度本模块内部实现与底座，严禁依赖其他兄弟模块。
- `src/app/` 与 `src/features/` 零裸 `"user://"` 字面量，持久化仅允许在 `data/*_entity.gd` 中通过 `StorageItem.for_config` / `for_save` 声明。
- 按需分包统一由 `pack.json` 声明依赖，严禁 `mod.json`。
