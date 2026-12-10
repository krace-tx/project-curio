# Game · Scenes 局外常驻场景垂直模块层

> 归属 `base.spck` 常驻层，每个 `<scene_name>/` 为一个内聚垂直场景包，采用 **根入口与控制层 + 表现层 + 按需纯领域层 + 按需局部驱动层** 四层单向架构。

## 一、Godot 4 场景包标准目录拓扑

Godot 中场景与预制体统一为 `PackedScene`（`.tscn`）：顶层入口 `.tscn` 与根脚本同处场景包根目录，局部子面板 `.tscn` 与其表现脚本在 `presentation/` 内就近成对存放，禁止拆分独立的 `prefabs/` 或 `scenes/` 镜像资产目录。

```text
src/game/scenes/<scene_name>/
|-- _doc_<scene_name>.md
|-- <scene_name>_scene.tscn              # 顶层场景入口资产，根节点挂载 <scene_name>_scene.gd
|-- <scene_name>_scene.gd                # 控制层根入口：extends BaseScene，有效行 <= 140，接收前置 inject
|-- controller/                          # [按需] 复杂场景拆出的子控制器：extends RefCounted，协调多流交互
|-- presentation/                        # [必选] 表现层：根视图及子面板 .tscn + .gd 成对内聚，只渲染与抛 signal
|   |-- <scene_name>_view.gd
|   `-- <unit>/
|       |-- <scene_name>_<unit>_panel.tscn
|       `-- <scene_name>_<unit>_panel.gd
|-- domain/                              # [按需] 本场景纯领域层：局部状态、纯规则与纯算法，0 Node / 0 App / 0 I/O
`-- runtime/                             # [按需] 本场景局部驱动层：播控适配器、热区输入驱动、局部缓存，随退场 dispose
```

## 二、四层单向依赖与编码红线

1. **控制层（`<scene_name>_scene.gd` + `controller/`）**：唯一允许通过 [`GameAssembler`](../composition/game_assembler.gd) 前置 `inject(...)` 接收 [`GameRouter`](../router/game_router.gd) 与全局 [`services/`](../services/_doc_services.md) 的入口；监听 `presentation/` 信号，调度 `domain/`、`runtime/`、全局服务与路由，并将只读快照推回 `presentation/`；严禁存放子 `.tscn`。
2. **表现层（`presentation/`）**：承载所有本场景专属面板、背景、局部浮层与 UI 动效；仅消费 `domain/` 或 `services/contracts/` 只读数据渲染画面并向上发射 `signal`；严禁引用 `controller/`、`runtime/`、`GameRouter`、具体业务服务或 `App.storage / App.net / App.auth`；跨两个及以上场景复用的组件上提至 [`widgets/`](../widgets/_doc_widgets.md)。
3. **本场景纯领域层（`domain/` · 按需）**：纯内存确定性计算与局部状态模型，仅继承 `RefCounted` 或 `BaseParams`；门禁强制 0 `Node`、0 `.tscn`、0 `src/assets/`、0 `App.*`、0 `EventBus`，支持纯内存毫秒级单测。
4. **本场景局部驱动层（`runtime/` · 按需）**：封装与引擎底层或媒体 I/O 打交道的场景局部适配器，如视频分支预热播控、音画字幕同步、手势采样与局部缓存；严禁存放 `.tscn`、严禁反向持有或操作 `presentation/` 节点，必须在场景 `_on_exit()` 时对称执行 `dispose()` 释放句柄。
5. **跨场景零直连**：严禁 `scenes/<scene_a>/` 直接引用兄弟场景 `scenes/<scene_b>/`，跨场景跳转与传参一律经由 [`GameRouter`](../router/game_router.gd)。
