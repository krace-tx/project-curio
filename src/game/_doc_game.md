# Game 游戏宿主、组合根与业务层

> 归属游戏应用闭环层，在 [`src/framework/`](../framework/_doc_framework.md) 纯引擎技术底座之上按纵向架构职责划分为八大正交目录，根目录严禁散落业务脚本或伪装全局上下文。

## 八大职责分层

| 二级目录 | 分包归属 | 架构职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `bootstrap/` | 常驻 `base.spck` | 进程冷启骨架、四档运维环境预设、本地补丁预挂、模块清单校验与着色器预热 | [`_doc_bootstrap.md`](bootstrap/_doc_bootstrap.md) |
| `ui/` | 常驻 `base.spck` | 跨玩法通用界面宿主母版：模态弹窗栈、全局提示画布入口与 UI 输入门控 | [`_doc_ui.md`](ui/_doc_ui.md) |
| `composition/` | 常驻 `base.spck` | 顶层唯一组合根：显式构造全局业务服务与路由器、接通跨模块联线、注册场景注入器与逆序停机 | [`_doc_composition.md`](composition/_doc_composition.md) |
| `router/` | 常驻 `base.spck` | 逻辑路由表、鉴权守卫、进退局按需 `.spck` 分包挂载解挂与纯数据会话交接 | [`_doc_router.md`](router/_doc_router.md) |
| `services/` | 常驻 `base.spck` | 全局有状态业务服务与内聚纯领域算法，统一继承 `RefCounted` 或 `BaseParams`，零 `Node` 依赖 | [`_doc_services.md`](services/_doc_services.md) |
| `gameplay/` | `core` 常驻 + `<mode_id>.spck` 按需 | 局内通用基座与可插拔玩法舞台包，运行期对局外 `services / scenes / widgets` 零引用 | [`_doc_gameplay.md`](gameplay/_doc_gameplay.md) |
| `scenes/` | 常驻 `base.spck` | 局外顶层 `BaseScene` 场景装配薄壳，通过前置 `inject` 接收最小所需服务并驱动子 `widgets` | [`_doc_scenes.md`](scenes/_doc_scenes.md) |
| `widgets/` | 常驻 `base.spck` | 跨场景复用的纯表现 `Control` 业务组件，仅暴露数据绑定接口与向上抛出的交互 `signal` | [`_doc_widgets.md`](widgets/_doc_widgets.md) |

## 单向依赖与隔离铁律

1. **宿主与组合根严格分层**：`bootstrap/` 与 `ui/` 仅依赖 [`src/framework/`](../framework/_doc_framework.md)，保持跨项目零业务耦合；`composition/` 站在全工程依赖图最顶端，代码层无任何同级目录反向引用 `composition/` 或 `bootstrap/`。
2. **零全局业务定位器**：严禁新增业务 Autoload 或静态全局容器；纯脚本走 `_init` 构造注入，`.tscn` 场景走 [`SceneRouter.set_scene_injector`](../framework/content/scene/scene_router.gd) 前置最小权限注入。
3. **局内外纯数据交接**：局外与局内仅通过 [`GameplayLaunchSpec`](router/types/gameplay_launch_spec.gd) 与 [`GameplayExitReport`](router/types/gameplay_exit_report.gd) 解耦，支持断线重连直进、编辑器 F6 单局直跑与退局分包热卸载。
