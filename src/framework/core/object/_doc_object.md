# Core · Object 对象缓存、内存计量、节点树与空间数学

> 提供无业务耦合的字节预算淘汰缓存、`O(1)` 内存计量、场景树节点生命周期控制与零开方空间数学投影。

- [`budget_cache.gd`](budget_cache.gd)：`BudgetCache` 惰性 TTL 与字节水位 LRU 淘汰容器，支持钉住与批量修剪。
- [`memory_meter.gd`](memory_meter.gd)：`MemoryMeter` 纯 `O(1)` 估算纹理、资源、容器与 `Variant` 内存占用字节数，与 `BudgetCache` 配套使用。
- [`node_tree.gd`](node_tree.gd)：`NodeTree` 提供节点安全挂载、场景实例化、克隆、安全销毁、清空子节点与就绪等待。
- [`spatial_math.gd`](spatial_math.gd)：`SpatialMath` 提供 2D/3D 零开方距离圆环扇形探测、网格拓扑映射、角度插值与 `Control` / `Camera3D` 跨空间投影。
