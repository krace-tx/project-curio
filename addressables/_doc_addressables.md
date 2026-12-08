# Addressables · 项目寻址分包配置仓

> 集中存放项目级寻址分包组规则、全局三态模拟配置以及构建期自动编译产出的运行时目录与切片计划。
> 彻底取代散落在 `src/` 业务目录内的旧式 `pack.json`，业务源码树保持零分发配置污染。

```text
addressables/
|-- _doc_addressables.md
|-- settings.tres
|-- groups/
|   |-- framework.tres
|   |-- assets_arena.tres
|   |-- content_wuwa_roster.tres
|   `-- gameplay_boss_pvp.tres
|-- slice_plan.json
|-- runtime_catalog.json
`-- address_keys.gd
```
