# Platform · 操作系统、外部 I/O 与发行平台通道域

> 承载跨越进程边界与外部环境交互的全部底层通道，仅单向依赖 `core/`，零游戏业务与 `systems/` 反向耦合。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `io/` | [`SandboxFS`](io/sandbox_fs.gd)、[`FileIO`](io/file_io.gd) | 沙盒卷边界、目录树与条目管理、`.spck` 资源实体化及事务级原子内容读写 | [`_doc_io.md`](io/_doc_io.md) |
| `env/` | [`RuntimeEnvironment`](env/runtime_environment.gd) | 环境预设注册表挂载、检查器 `.tres` 快捷切换与发布态防降级守卫 | [`_doc_env.md`](env/_doc_env.md) |
| `logger/` | [`BaseFrameworkLogger`](../core/logging/base_framework_logger.gd) | 基于运行环境阈值的分级格式化日志与环形诊断缓冲实现 | [`_doc_logger.md`](logger/_doc_logger.md) |
| `network/` | [`BaseNetworkClient`](network/base_network_client.gd) | 并发队列 HTTP 请求、弱网指数退避重试、401 单飞续期与断点续传 | [`_doc_network.md`](network/_doc_network.md) |
| `storage/` | [`BaseStorageSystem`](storage/base_storage_system.gd) | 本地原子压缩加密落盘、`.bak` 损毁自愈、版本迁移链与强类型云盘同步 | [`_doc_storage.md`](storage/_doc_storage.md) |
| `auth/` | [`AuthSystem`](auth/auth_system.gd) | Steam 与本机设备指纹游客凭证采集、本地直通会话签发与可选后端网关换票 | [`_doc_auth.md`](auth/_doc_auth.md) |
