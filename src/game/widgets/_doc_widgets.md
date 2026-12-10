# Game · Widgets 跨场景复用业务组件层

> 归属 `base.spck` 常驻层，存放带游戏业务语义的可复用 `Control` 或 `Node2D` 表现组件。

## 纯表现铁律

1. **数据进、信号出**：仅对外暴露 `bind(...)` / `clear()` 渲染接口与表达用户交互意图的 `signal`。
2. **零副作用隔离**：严禁直接调用 `App.storage`、`App.net`、`App.auth`、[`GameRouter`](../router/game_router.gd) 或任何 [`services/`](../services/_doc_services.md) 写接口。
