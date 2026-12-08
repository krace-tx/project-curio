# Core · 内核原语与公共契约底座

> 归属 L0 内核最底层，零磁盘 I/O、零网络、零上层分域与 `runtime/` 反向依赖，按单一职责收敛为 8 个内部无环的正交能力子域。

| 子目录 | 成员脚本 | 职责文档 |
| :--- | :--- | :--- |
| `result/` | `result.gd`、`framework_error.gd` | [`_doc_result.md`](result/_doc_result.md) |
| `logging/` | `base_framework_logger.gd`、`log_level.gd`、`raw_log.gd` | [`_doc_logging.md`](logging/_doc_logging.md) |
| `lifecycle/` | `task_scope.gd`、`node_tree.gd`、`base_scope_warmer.gd`、`focus_pause_policy.gd` | [`_doc_lifecycle.md`](lifecycle/_doc_lifecycle.md) |
| `async/` | `cancellation_token.gd`、`cooldown_scheduler.gd` | [`_doc_async.md`](async/_doc_async.md) |
| `codec/` | `base_params.gd`、`resource_codec.gd`、`script_schema_registry.gd`、`variant_codec.gd`、`zstd_codec.gd` | [`_doc_codec.md`](codec/_doc_codec.md) |
| `memory/` | `budget_cache.gd`、`memory_meter.gd` | [`_doc_memory.md`](memory/_doc_memory.md) |
| `crypto/` | `crypto_digest.gd`、`crypto_cipher.gd`、`uuid.gd` | [`_doc_crypto.md`](crypto/_doc_crypto.md) |
| `math/` | `spatial_math.gd` | [`_doc_math.md`](math/_doc_math.md) |
