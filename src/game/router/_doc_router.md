# Game · Router 路由与对局分包调度层

> 归属 `base.spck` 常驻层，封装在底层 [`SceneRouter`](../../framework/content/scene/scene_router.gd) 与 [`Addressables`](../../../addons/addressables/runtime/addressables.gd) 之上，统一掌管全游戏逻辑导航、路由守卫与局内外分包流转。

```text
src/game/router/
|-- _doc_router.md
|-- route_table.gd
|-- game_router.gd
`-- types/
    |-- gameplay_launch_spec.gd
    `-- gameplay_exit_report.gd
```

## 核心职责

- [`RouteTable`](route_table.gd)：登记逻辑路由标识、寻址键、前置分包组与鉴权标志，严禁静态导出 `PackedScene` 以免将按需分包锁死进首包。
- [`GameRouter`](game_router.gd)：执行 `navigate_async` 守卫切场、`enter_gameplay_async` 按单挂载 `.spck` 分包进局，以及 `exit_gameplay_async` 结算回调、退回局外与闲置纯资源分包热卸载。
- [`GameplayLaunchSpec`](types/gameplay_launch_spec.gd) / [`GameplayExitReport`](types/gameplay_exit_report.gd)：局外与局内舞台之间唯一的纯数据交接契约。
