# Game · Gameplay 局内玩法与仿真域

> 承载局内共享基座 `core/` 与按玩法词根独立分包的可插拔玩法目录 `<mode_id>/`。

```text
src/game/gameplay/
|-- _doc_gameplay.md
|-- core/
|   |-- _doc_core.md
|   `-- base_gameplay_stage.gd
`-- <mode_id>/
    |-- _doc_<mode_id>.md
    |-- stage/
    |-- rules/
    |-- hud/
    |-- defs/
    `-- tables/
```

## 边界与分包约束

- `core/` 随 `base.spck` 常驻，提供 [`BaseGameplayStage`](core/base_gameplay_stage.gd) 舞台基座、跨玩法通用规则及可选 `native/` C++ 仿真核。
- 每个 `<mode_id>/` 在 [`res://addressables/groups/`](../../../addressables/_doc_addressables.md) 配置为独立的 `"gameplay_<mode_id>"` 按需分包组。
- 运行期对 `src/game/{services, scenes, widgets}` 保持零引用，仅消费 [`GameplayLaunchSpec`](../router/types/gameplay_launch_spec.gd) 并通过 `finish_stage_async` 输出 [`GameplayExitReport`](../router/types/gameplay_exit_report.gd)。
