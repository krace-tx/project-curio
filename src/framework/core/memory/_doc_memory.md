# Core · Memory 内存计量与预算缓存容器

> 提供常数级内存字节估算与带水位线、TTL 及钉住保护的纯内存缓存容器。

- [`budget_cache.gd`](budget_cache.gd)：`BudgetCache` 基于字节预算上限、水位比例、TTL 过期与 Pin 钉住锁定的 LRU 缓存容器。
- [`memory_meter.gd`](memory_meter.gd)：`MemoryMeter` 零循环、零堆分配的 `Variant` 与 `Resource` 内存及显存体积常数级估算器。
