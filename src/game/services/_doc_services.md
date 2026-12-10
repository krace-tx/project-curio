# Game · Services 全局业务服务层

> 归属 `base.spck` 常驻层，按业务切片目录收纳持有运行态状态、对接沙盒持久化或平台 I/O 的业务服务，以及各服务内部高内聚的纯内存领域模型与纯计算规则。

```text
src/game/services/
|-- _doc_services.md
|-- contracts/
|   |-- _doc_contracts.md
|   `-- base_game_service.gd
`-- <service_slice>/
    |-- *_service.gd
    |-- *_entity.gd
    |-- *_snapshot.gd
    `-- *_rule.gd / *_graph.gd / *_builder.gd / *_evaluator.gd
```

## 边界与纯度门禁

1. **无头纯逻辑铁律**：全目录严禁继承或实例化 `Node`、严禁存放 `.tscn` 场景、严禁静态引用 [`src/assets/`](../../assets/_doc_assets.md) 媒体资产，确保 100% 脱离场景树即可执行毫秒级内存单测。
2. **沙盒持久化独占**：仅各业务切片下的 `*_entity.gd` 允许调用 [`StorageItem.for_config`](../../framework/platform/storage/types/storage_item.gd) 或 `StorageItem.for_save`，且 `STORAGE_DOMAIN` 必须与所属切片目录名一致。
3. **内聚纯领域零 I/O**：切片内以 `*_rule.gd`、`*_graph.gd`、`*_builder.gd`、`*_evaluator.gd`、`*_engine.gd` 命名的纯领域算法文件严禁触碰 `App.*` 或 `EventBus`。
4. **服务间零隐式横切**：平级业务服务禁止私自连接彼此信号，跨服务事件联动统一收口于 [`composition/cross_domain_wiring.gd`](../composition/cross_domain_wiring.gd)。
