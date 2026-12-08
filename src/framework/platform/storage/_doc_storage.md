# Framework · Storage

> 本地原子加密持久化与强类型云盘同步服务，公开契约为 [`BaseStorageSystem`](base_storage_system.gd)，通过 `App.storage` 访问。

```text
src/framework/platform/storage/
|-- _doc_storage.md
|-- base_storage_system.gd
|-- types/
|   `-- storage_item.gd
`-- internal/
    |-- storage_system.gd
    |-- disk_storage_driver.gd
    |-- cloud_storage_backend.gd
    `-- storage_migrator.gd
```

## 核心设计机制

1. **直连内存快取与深拷贝隔离**：[`StorageSystem`](internal/storage_system.gd) 直接持有 [`BudgetCache`](../../core/memory/budget_cache.gd)，对可变容器读写强制深拷贝隔离，彻底消除多层缓存套娃与外部引用污染。
2. **本地原子加密与容灾自愈**：[`DiskStorageDriver`](internal/disk_storage_driver.gd) 以强类型签名执行 `.tmp` 原子写入、`.bak` 备份自愈、ZSTD 帧压缩与设备绑定 AES-256 认证加密。
3. **显式强类型云盘后端**：[`CloudStorageBackend`](internal/cloud_storage_backend.gd) 按 [`StorageItem`](types/storage_item.gd) 强类型配置支持 `pull_cloud_async` 与 `push_cloud_async` 双通道同步，兼容自建 HTTP 接口与 Steam Cloud。
4. **版本迁移与防降级保护**：[`StorageMigrator`](internal/storage_migrator.gd) 自动沿注册迁移链升级旧档，并在检测到高版本存档时拒绝降级覆盖。

## 沙盒持久化目录拓扑

```text
user://
|-- config/<domain>/<subject>.json
|-- saves/<domain>/<subject>.sav
|-- cache/
|   |-- res/
|   |-- video/
|   `-- net/
|-- tmp/storage/
`-- logs/
```
