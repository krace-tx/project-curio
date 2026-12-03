# Core 内核基础层

> 归属 L0 内核层，零 `servers/` 与 `runtime/` 反向依赖，按技术领域收敛为 5 个纯能力域，彻底消除 `utils/` 杂物袋目录与 `*Utils` 后缀。

| 子目录 | 成员脚本 | 职责文档 |
| :--- | :--- | :--- |
| `types/` | `result.gd`、`framework_error.gd`、`log_level.gd`、`raw_log.gd`、`focus_pause_policy.gd`、`uuid.gd`、`version.gd`、`time_format.gd` | [`_doc_types.md`](types/_doc_types.md) |
| `async/` | `task_scope.gd`、`cancellation_token.gd`、`cooldown_scheduler.gd` | [`_doc_async.md`](async/_doc_async.md) |
| `codec/` | `base_params.gd`、`resource_codec.gd`、`script_schema_registry.gd`、`variant_codec.gd`、`image_codec.gd`、`zstd_codec.gd` | [`_doc_codec.md`](codec/_doc_codec.md) |
| `io/` | `sandbox_fs.gd`、`file_io.gd`、`crypto_digest.gd`、`crypto_cipher.gd` | [`_doc_io.md`](io/_doc_io.md) |
| `object/` | `budget_cache.gd`、`memory_meter.gd`、`node_tree.gd`、`spatial_math.gd` | [`_doc_object.md`](object/_doc_object.md) |
