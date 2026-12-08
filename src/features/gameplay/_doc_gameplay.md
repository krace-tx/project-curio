# Features · Gameplay 局内玩法模式域

> 归属按需分包容器域，供具体项目在第三层按玩法词根生长副本、讨伐、肉鸽、竞技等独立对局规则状态机与局内专属界面。
>
> **边界约束**：每个三级玩法子模块通过 `res://addressables/groups/` 配置为 `"gameplay_<mod>"` 按需分包组，向下复用 [`features/core`](../core/_doc_core.md) 通用战斗内核，对局结束向 [`app/session`](../../app/session/_doc_session.md) 输出纯数据结算单。
