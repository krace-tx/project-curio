---
name: framework-aware
description: >-
  架构规范、模块设计与框架感知编码技能。在编写或修改涉及框架封装、3+1 游戏原生架构（addons / framework / app / assets / features）、按需分包清单 pack.json、模块公开 API 门面与事件（*_api.gd / *_events.gd / EventBus）、基类继承（BaseScene, BaseView, BaseDialog, BaseParams）、全局门面调用 App.xxx、本地沙盒持久化（user:// 与 StorageItem）、统一资产仓库治理（src/assets/）、工具类使用及编写架构文档（_doc_*.md 与 ## 注释）前自动触发，强制执行文档检索注入与 R01~R21 自动化合规门禁。
---

# 框架感知与架构治理技能

> **核心宗旨**：严禁凭经验臆造代码或堆砌上帝类。涉及 `src/framework/`、`src/bootstrap/`、`src/features/`、`native/` 扩展、沙盒持久化、分包资产引用或技术文档时，必须先查阅对应 `_doc_*.md` 与 Wiki 蓝图，严格遵循 3+1 单向依赖、静态类型与行数熔断红线。
> **架构模式**：采用渐进式文档路由设计，各领域深度规范按需查阅 `references/` 与 `examples/`。

---

## 一、触发判定流

当任务或修改意图满足以下任一条件时，必须触发本技能流程：

```text
收到任务 / 准备设计或编码
       │
       ▼
是否涉及以下动作？
├── 1. 新建或重构 src/framework/{core,servers,runtime}/、src/bootstrap/、src/features/<domain>/
├── 2. 新建或修改继承自 BaseScene / BaseView / BaseDialog / BaseParams / Base* 门面的脚本
├── 3. 调用全局服务、事件总线或模块 API（App.xxx, EventBus, ScenePaths, *_api.gd）
├── 4. 设计领域数据与契约（*Config, *Entity, *Store, *State, *Data, *Params, *Context）
├── 5. 读写本地沙盒持久化或缓存（user://, StorageItem.for_config / for_save, SandboxFS.USER_*_DIR, FileIO）
├── 6. 使用框架内核能力（TaskScope, BudgetCache, MemoryMeter, NodeTree, SpatialMath, FileIO, SandboxFS, CryptoDigest, CryptoCipher, ZstdCodec）
├── 7. 新增、重命名、移动或引用 src/assets/ 资产与 src/features/<mod>/tables 静态表
├── 8. 编写或更新架构设计文档 _doc_*.md、开发规范文档或 GDScript ## 文档注释
       │
       ├── 【是】 ──► 扫描关键词 ➔ 查阅注入文档 ➔ 声明 ➔ 编码/撰文 ➔ R01~R21 门禁校验
       └── 【否】 ──► 纯外部与代码库无关问答，直接执行
```

---

## 二、Skill Wiki 知识索引导航 (Wiki Sitemap)

```text
.agents/skills/framework-aware/
├── SKILL.md                              # [当前主入口] 规范总则、触发流、声明契约与 R01~R20 门禁速查
├── references/                           # [Wiki 核心规范库]
│   ├── keyword_matrix.md                 # 关键词 ➔ 文档路径 ➔ 核心约束 路由检索矩阵
│   ├── architecture_rules.md             # 架构与编码铁律：正交六域 DAG、文件夹纯度、行数熔断、资产/沙盒拓扑与强类型红线
│   ├── module_and_doc_design.md          # 模块设计与文档编写蓝图：Framework 四层、Domains CQRS+管线、Screens 孤岛、Stages ECBP
│   └── verification_checklist.md         # 编码前/中/后三阶段合规质量自查清单
├── examples/                             # [Few-Shot 黄金范例库]
│   └── code_patterns.md                  # 薄装配壳/TaskScope、CQRS 命令与查询、弹窗、沙盒持久化、构造 DI、Variant 强类型对比
└── scripts/                              # [自动化合规引擎]
    ├── check_compliance.py               # 极简 CLI 入口：支持全量/单规则(--rule)/JSON(--json)执行
    ├── check_syntax.gd                   # Godot Headless 全量 GDScript 语法与静态类型编译扫描器
    └── compliance/                       # 模块化合规规则引擎包 (models / context / reporter / rules/*)
```

### 快速导航直达
- **关键词与 `_doc_*.md` 路由检索**：阅读 [references/keyword_matrix.md](references/keyword_matrix.md)
- **架构铁律、正交六域防火墙与行数熔断规范**：阅读 [references/architecture_rules.md](references/architecture_rules.md)
- **模块架构设计（Framework / CQRS 领域 / Screen 孤岛 / Stage ECBP）**：阅读 [references/module_and_doc_design.md](references/module_and_doc_design.md)
- **编码前/中/后三阶段合规自查表**：阅读 [references/verification_checklist.md](references/verification_checklist.md)
- **黄金代码范式与反模式对照**：阅读 [examples/code_patterns.md](examples/code_patterns.md)

---

## 三、标准化执行五步法 (The 5-Step Workflow)

```mermaid
flowchart LR
    A["1. 扫描 (Scan)"] --> B["2. 路由 (Route)"]
    B --> C["3. 注入 (Inject)"]
    C --> D["4. 编码与撰文 (Implement)"]
    D --> E["5. 门禁验证 (Verify)"]
```

1. **扫描**：识别目标域与分包归属 `app/{boot,settings,account,session,ui}`、`features/core`、`features/lobby`、`features/meta/*`、`features/gameplay/*`、`features/content/*`。
2. **路由**：对照 [references/keyword_matrix.md](references/keyword_matrix.md) 与 [references/module_and_doc_design.md](references/module_and_doc_design.md) 锁定目标 `_doc_*.md`。
3. **注入**：读取目标 `_doc_*.md` 提取基类、公开 API 与行数预算约束。
4. **编码与撰文**：按静态类型规范编写小而专一的文件，同步维护 `_doc_*.md` 与 `##` 注释。
5. **门禁验证**：运行 `check_compliance.py` 确保 `R01 ~ R21` 全部通过。

---

## 四、回复声明格式契约 (Declaration Contract)

在回复用户时，若触发了本技能，必须在回复最开头输出加载状态声明框（列出实际查阅的文档）：

```text
┌─────────────────────────────────────────────────────────────┐
│  📚 [SKILL] framework-aware 已激活                          │
│  ─────────────────────────────────────────────────────────  │
│  • 已查阅文档:                                              │
│    - src/framework/servers/scene/_doc_scene.md              │
│    - src/framework/core/_doc_core.md                        │
│  • 遵循约束: 方案 C 三层单向依赖、100% 静态类型与 R01~R21   │
└─────────────────────────────────────────────────────────────┘
```

---

## 五、R01 ~ R21 自动化合规门禁速查

每次完成代码编写或重构后，**必须**运行自动化合规引擎验证：

```bash
# 1. 全量执行 R01~R21 架构合规扫描 + Godot Headless 全项目静态编译检查
python3 .agents/skills/framework-aware/scripts/check_compliance.py

# 2. 按需单独验证指定规则
python3 .agents/skills/framework-aware/scripts/check_compliance.py --rule R17 --rule R19 --rule R20

# 3. 列出所有已注册规则或输出 JSON 诊断报告
python3 .agents/skills/framework-aware/scripts/check_compliance.py --list-rules
python3 .agents/skills/framework-aware/scripts/check_compliance.py --json
```

| 规则 ID | 门禁校验维度 | 核心约束摘要 |
| :--- | :--- | :--- |
| **`R01`** | 网络门面命名 | 统一使用 `App.net`，严禁已废弃的 `App.network` |
| **`R02`** | 编解码基建路径 | 统一使用 `src/framework/core/codec/`，禁用旧 `infra/param/` 与 `infra/params/` |
| **`R03`** | 视频资产容器 | 统一使用复数 `assets/videos/` 容器路径 |
| **`R04`** | 日志服务路径 | 统一使用完整名词 `src/framework/servers/logger/` |
| **`R05`** | 显示与视频层 UI 解耦 | `src/framework/servers/display/` 与 `video/` 内零业务弹窗与硬编码 UI 遮罩 |
| **`R06`** | 方案 C 三层拓扑与 5 域约束 | `src/framework/` 严格锁定 `core/servers/runtime`，`core/` 仅允许 `types/async/codec/io/object` 五域且禁止 `utils/` 与 `impl/`；校验 `app/assets/features/test` 与 `pack.json` |
| **`R07`** | 框架与通用插件纯净边界 | `src/framework/` 与通用 `addons/` 零业务路径与具体项目标识泄漏 |
| **`R08`** | 框架内部显式 DI | `src/framework/core/` 与 `src/framework/servers/` 内部零 `App.xxx` 隐式调用 |
| **`R09`** | 核心服务依赖清单 | 17 大核心服务 `servers/*/internal/` 主实现类声明 `MODULE_ID` / `REQUIRED_MODULES` / `OPTIONAL_MODULES` |
| **`R10`** | 门面边界隔离 | `bootstrap`、`modules` 与 `test` 严禁引用 `framework/servers/*/internal/` 与 `framework/runtime/internal/` 私有类 |
| **`R11`** | 内核角色命名与反杂物袋门禁 | 统一使用 `ImageCodec`、`ResourceCodec`、`ZstdCodec`、`FileIO`、`SandboxFS`、`CryptoDigest`、`CryptoCipher`、`MemoryMeter`、`NodeTree`、`SpatialMath`、`Uuid`、`Version`、`TimeFormat`，严禁 `*Utils` / `*Helper` / `*Ops` 回流 |
| **`R12`** | GDScript 编译与静态类型 | Godot Headless 全量 `.gd` 编译 0 Error、0 Warning |
| **`R13`** | 日志规范 | `src/` 下严禁残留原生 `print()`，统一走 `App.logger` |
| **`R14`** | 统一资产池与分包归属 | 媒体资产统一置于 `src/assets/` 并按 `pack.json` 灵活切片；`framework/`、`app/boot/` 与 `data/` 零资产引用；禁跨包私引 |
| **`R15`** | 全局类名直呼 | 已声明 `class_name` 的脚本严禁使用 `preload`/`load` 冗余别名 |
| **`R16`** | 沙盒双层拓扑与领域归属 | 业务层零裸 `"user://"`；仅 `data/*_entity.gd` 可调用 `StorageItem.for_config/for_save` 且 `STORAGE_DOMAIN` 对齐模块名 |
| **`R17`** | 三层防火墙与包边界 | `core/` 零上向引用 `servers/` 与 `runtime/`；`servers/` 零引用 `runtime/` 且禁止跨服穿透 `internal/`；业务域存在时校验 3+1 与分包边界 |
| **`R18`** | 模块类名前缀隔离 | `lobby/system/gameplay/content` 类名对齐模块域名 |
| **`R19`** | 反上帝类行数与函数熔断 | 有效代码行：装配壳 ≤ 140，普通脚本 ≤ 220，单函数体 ≤ 55 |
| **`R20`** | 活体 `_doc_*.md` 与索引零死链 | 框架三层、五内核域、17 服务与活跃模块必配 `_doc_<name>.md`，链接与 `keyword_matrix.md` 路径 100% 有效 |
| **`R21`** | `.spck` 虚拟路径防枚举门禁 | 除底层 `core/io/sandbox_fs.gd` 外严禁裸调 `DirAccess` 或 `ResourceLoader.list_directory` |

---

## 六、Wiki 维护与演进准则

1. **文档先行与同步**：新增或重构 `src/framework/`、`src/bootstrap/`、`src/features/` 模块时，必须维护对应 `_doc_*.md` 并同步更新 [references/keyword_matrix.md](references/keyword_matrix.md)。
2. **杜绝幽灵条目**：严禁向 `keyword_matrix.md` 中添加不存在真实文件的路径（`R20` 自动扫描拦截）。
3. **规则与文档闭环**：每当提炼出新的架构约束时，优先在 `.agents/skills/framework-aware/scripts/compliance/rules/` 中沉淀为可自动执行的静态规则，并同步更新本 Wiki。
