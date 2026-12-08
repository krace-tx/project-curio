# Patch · 分包热更新状态机与断点续传调度系统

## 核心定位

框架层纯无头热更新核心逻辑子系统，门面为 [`BasePatchSystem`](base_patch_system.gd)。
严禁包含界面表现，负责远端签名清单验签、差异规划与拓扑依赖展开、HTTP Range 断点续传与镜像故障切换、本地 A/B 双清单防变砖回滚，以及重启组与热挂载组分流决策。

> [!NOTE]
> 当前 `content/patch/` 目录暂按原结构完成分域归位，具体分包热更新与 DLC 挂载机制有待后续专项评审重构。

```text
src/framework/content/patch/
├── _doc_patch.md
├── base_patch_system.gd
├── types/
│   ├── patch_state.gd
│   ├── patch_config.gd
│   ├── patch_manifest.gd
│   ├── patch_pack_entry.gd
│   ├── patch_plan.gd
│   └── patch_apply_report.gd
└── internal/
    ├── patch_system.gd
    ├── patch_manifest_verifier.gd
    ├── patch_diff_planner.gd
    ├── patch_resumable_downloader.gd
    ├── patch_store.gd
    └── patch_mounter.gd
```

| 脚本文件 | 职责定位 |
| :--- | :--- |
| [`base_patch_system.gd`](base_patch_system.gd) | 公开门面契约 `BasePatchSystem` |
| [`types/patch_state.gd`](types/patch_state.gd) | 状态机枚举与错误码 `PatchState` |
| [`types/patch_config.gd`](types/patch_config.gd) | 运行时参数与适配器回调 `PatchConfig` |
| [`types/patch_manifest.gd`](types/patch_manifest.gd) | 远端与本地签名清单模型 `PatchManifest` |
| [`types/patch_pack_entry.gd`](types/patch_pack_entry.gd) | 单分包元数据 `PatchPackEntry` |
| [`types/patch_plan.gd`](types/patch_plan.gd) | 差异规划快照 `PatchPlan` |
| [`types/patch_apply_report.gd`](types/patch_apply_report.gd) | 更新与挂载执行报告 `PatchApplyReport` |
| [`internal/patch_system.gd`](internal/patch_system.gd) | 状态机总控与单飞防重入 `PatchSystem` |
| [`internal/patch_manifest_verifier.gd`](internal/patch_manifest_verifier.gd) | 远端清单拉取、验签与防回滚校验 |
| [`internal/patch_diff_planner.gd`](internal/patch_diff_planner.gd) | 启动与按需差异计算及依赖拓扑展开 |
| [`internal/patch_resumable_downloader.gd`](internal/patch_resumable_downloader.gd) | 多镜像切流、退避重试与双重验签策略器 |
| [`internal/patch_store.gd`](internal/patch_store.gd) | 沙盒暂存区、双清单与启动看门狗存储 |
| [`internal/patch_mounter.gd`](internal/patch_mounter.gd) | 挂载状态与本进程已加载模块追踪器 |

---

## 一、 核心能力边界

1. **双轨生效分流**：变更集含 `restart_required = true` 或命中本进程已加载分包时，原子提交 `active_manifest.json` 并返回 `RESTART_REQUIRED` 交由宿主重启预挂载；纯未加载按需分包则在同进程直接热挂载进 VFS。
2. **弱网与镜像容灾**：通过 `.part` 文件记录偏移并发送 `Range: bytes=<offset>-`，完整处理 `206` 续传、`200` 降级、`416` 重置与流中断重连；单包 SHA-256 或头部验签失败立即删残片并切换备用镜像。
3. **A/B 双清单、看门狗与分包卸载**：连续未确认启动达到 `max_unconfirmed_boots` 时自动将 `active_manifest` 回滚至 `last_good_manifest` 并拉黑故障 `release_seq`；支持 `uninstall_pack` 卸载未加载的按需分包以回收磁盘空间。
4. **单飞并发防重入与后台静默预下**：对 `check_boot_update_async`、`apply_pending_update_async`、同 `pack_id` 的 `ensure_pack_ready_async` 与 `prefetch_installed_packs_async` 自动合并并发下载任务，杜绝重复下载与提前挂载。
