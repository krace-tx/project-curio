# Framework · Asset

> 统一资产加载与生命周期管理门面，对外公开契约为 [`BaseAssetSystem`](base_asset_system.gd)，提供同步缓存直通、信号驱动并发加载合并、双阶段真并发批量预热与字节预算缓存。

```text
src/framework/content/asset/
|-- _doc_asset.md
|-- base_asset_system.gd
`-- internal/
    |-- asset_system.gd
    `-- resource_loader_adapter.gd
```

## 核心设计特性

1. **同步缓存直通**：高频场景通过 `App.asset.get_cached(path)` 同步读取已缓存资源并自动提升引擎底层缓存，零协程状态机分配与零帧延迟。
2. **信号驱动并发合并**：同一路径并发调用 `load` 共享单飞信号票据，底层加载完成当帧立即唤醒所有等待协程。
3. **双阶段真并发批量预加载**：`preload_batch` 先向引擎多线程队列批量派发全部未缓存路径，再按帧合成平滑进度。
4. **直连预算缓存与钉住防驱逐**：`AssetSystem` 直接持有 [`BudgetCache`](../../core/memory/budget_cache.gd) 并结合 [`MemoryMeter`](../../core/memory/memory_meter.gd) 执行体积估算、水位淘汰、`pin` 钉住保护与在途释放屏障。
