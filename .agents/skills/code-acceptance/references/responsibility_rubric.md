# 维度三 · 模块职责、内聚度与架构边界准则

模块职责评估是验收核心，占总分 `45%`，重点审查**单一职责**、**正交解耦**、**层级纯度**与**反上帝类健康度**。

## 一、3+1 分层与分包职责铁律

| 层级 / 区域 | 核心职责 | 严禁越权行为 |
| :--- | :--- | :--- |
| `addons/` | 项目无关通用工具与引擎插件 | 反向引用 `res://src/` 或硬编码项目名 |
| `src/framework/` | 六域正交引擎基础设施与 `runtime` 唯一组合根 | 混入业务 UI、玩法规则、具体模块名或在六域内隐式访问 `App.xxx` |
| `src/game/{bootstrap,ui,composition}/` | 冷启骨架、通用界面宿主与唯一顶层组合根：`bootstrap / ui` 零业务依赖，`composition` 集中装配与跨服务联线 | `bootstrap` 与 `ui` 反向引用业务层，或 `composition` 静态绑定按需 `.spck` 玩法包 |
| `src/assets/` | 纯媒体运行时资产池，由 `res://addressables/groups/` 集中编排切片 | 混入 `.gd` 脚本、DCC 源文件或旧式 `pack.json` |
| `src/game/services/` | 全局有状态业务服务与内聚纯领域算法、持久化实体与共享契约 | 继承或实例化 `Node`、引用 `.tscn` 或媒体资产、平级服务横切互引 |
| `src/game/scenes/<scene>/` | 四层内聚垂直场景包：根入口 + `controller / presentation / domain / runtime` | 建独立 `prefabs/` 镜像夹、`presentation` 直调 `runtime / controller / services`、`domain` 触碰 `Node` 或 `App` |
| `src/game/{widgets,gameplay}/` | 纯表现跨场景复用组件与可插拔局内舞台 | `widgets` 或 `hud` 直调 `App.storage`、`App.net`、`App.auth`；`gameplay` 依赖局外 `services / scenes / widgets` |
| `Addressables` 远端分包 | 按 `Local / Remote × Scripts / Assets` 四象限隔离的热更与按需切片 | 被底包或未声明依赖的其他分包静态硬引用符号或路径 |

## 二、高内聚与反上帝类检查清单

1. **职责单一性**：
   - 一个类应能用一句无“并且/同时/以及”的话描述职责；若需连接多个领域动作，说明存在拆分机会。
   - 装配壳 `*_screen.gd`、`*_stage.gd`、`*_actor.gd` 有效行数须 `<= 140`，业务脚本 `<= 220`，单函数 `<= 55`。
2. **控制扇出与签名复杂度**：
   - 单类公开方法数建议 `<= 12`，超出时评估是否混合了状态管理、IO 编排与表现逻辑。
   - 单函数参数超过 `5` 个时应收敛为强类型 `BaseParams` / `Config` / 数据类。
   - 函数嵌套缩进超过 `4` 层时应使用卫语句提前返回或拆分私有子函数。
3. **复杂度与反过度设计核查**：
   - 单函数近似圈复杂度控制在 `<= 10`，超过时通过卫语句、查表或步骤拆分降低分支纠缠。
   - 排查过度设计信号：无断环必要的单实现抽象接口、假想未来需求引入的工厂或策略壳、仅原样转发不增值的薄包装、过度碎片化的单方法小类。
4. **正交边界核查**：
   - 状态变更与只读查询分离：`rules/` 零副作用，`queries/` 零写操作，`commands/` 封装原子写事务。
   - 跨模块协作走单向契约：全局服务在 `game/composition/` 显式构造注入并集中联线，远端按需分包进场严格走 `GameRouter.enter_gameplay_async` ➔ `Addressables.ensure_group_ready_async` ➔ `App.scene.replace`。
   - 模块文档同步：每个业务模块须具备与目录结构一致的 `_doc_<short>.md`。

## 三、扣分判定标准

- **P0 阻断**：违反 `addressables/slice_plan.json` 跨包静态隔离；`domain/` 或 `data/` 混入 `Node`/资产；哑视图直调写命令或持久层；通用层反向依赖业务层；架构门禁 `R01~R21` 报错。
- **P1 整改**：单类混杂两类以上职责、薄壳超预算或变成上帝类、函数过长或深度嵌套、模块活文档与真实结构脱节。
- **P2 优化**：参数列表偏长可封装为值对象、局部重复胶水逻辑可提取公共辅助函数。
