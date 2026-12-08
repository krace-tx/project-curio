# Platform · IO 沙盒文件系统与原子读写通道

> 归属 `platform/io/` 外部通道层，统一收口沙盒目录拓扑、`.spck` 封包资源实体化与零 `DirAccess` 原子文件读写；纯内存密码学原语位于 [`core/crypto/`](../../core/crypto/_doc_crypto.md)。

- [`sandbox_fs.gd`](sandbox_fs.gd)：`SandboxFS` 统一维护 `user://config`、`user://saves`、`user://cache`、`user://tmp`、`user://logs` 沙盒路径常量、目录树生命周期、条目移动删除与 `.spck` 封包资源实体化，是全工程唯一豁免 `R21` 调用 `DirAccess` 的底层门面。
- [`file_io.gd`](file_io.gd)：`FileIO` 提供文本、字节、JSON、压缩与加密文件原子读写、文件哈希与头部页缓存预热，条目级操作全权委托 `SandboxFS`。
