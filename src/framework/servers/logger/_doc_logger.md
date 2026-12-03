# Framework · Logger (分级日志、富文本染色与环形诊断缓冲系统)

> 全项目统一的结构化分级日志与崩溃现场回溯基础设施（`App.logger` / [`BaseFrameworkLogger`](base_framework_logger.gd)）。
> 支持环境感知级别过滤、模块 Tag 分类追踪、控制台 BBCode 安全染色、调试器面板联动（`push_warning` / `push_error`）、1000 条环形内存缓冲导出（`dump()`）以及启动早期的静态无实例保底打印。

```text
src/framework/servers/logger/
├── _doc_logger.md              # 本文档
├── base_framework_logger.gd    # 公开门面契约 BaseFrameworkLogger
└── internal/                   # 私有实现收敛
    └── framework_logger.gd     # 门面实现：环境阈值推导、环形缓冲与安全染色
```

> 底层日志分级枚举 [`LogLevel`](../../core/types/log_level.gd) 与无实例静态保底输出 [`RawLog`](../../core/types/raw_log.gd) 位于 `core/types/`，供启动早期与 `core/` / `servers/` 底层安全调用，严禁绕过门面直调 `internal/framework_logger.gd`。

---

## 一、 核心工程设计机制

1. **环境感知阈值与显式依赖注入 (`MODULE_ID = &"logger"`)**：
   - 声明 `OPTIONAL_MODULES = [&"env"]`，在 `FrameworkRuntime` 启动阶段紧随 `RuntimeEnvironment` 之后构造并注入 `BaseRuntimeEnvironment`。
   - **自动分级策略**：生产环境（`env.is_prod() == true`）自动将 `min_level` 设为 `LogLevel.WARN`，屏蔽高频 `DEBUG / INFO` 日志开销；本地开发与测试环境默认设为 `LogLevel.DEBUG`。
2. **四级日志体系与双通道调试联动 (`LogLevel`)**：
   - `LogLevel.DEBUG (0)`：亮蓝 `#3B82F6`，开发期高频调试细节；
   - `LogLevel.INFO (1)`：灰白 `#D1D5DB`，关键生命周期节点与状态流转；
   - `LogLevel.WARN (2)`：橙黄 `#F59E0B`，可恢复异常（如网络重试、回退 `.bak`），同时调用 `push_warning(line)` 同步进入 Godot 调试器面板；
   - `LogLevel.ERROR (3)`：亮红 `#EF4444`，阻断性故障，同时调用 `push_error(line)` 同步进入 Godot 调试器面板并触发栈追踪。
3. **BBCode 防注入转义与统一时间戳格式**：
   - 输出格式统一为 `[YYYY-MM-DD HH:MM:SS] [LEVEL] [Tag] Message`（时间戳由无状态 [`TimeFormat.now_string()`](../../core/types/time_format.gd) 提供）。
   - 调用 `print_rich` 前自动将正文中的 `[` 转义为 `[lb]`，防止日志内容中包含数组文本（如 `[Shift + Q]`）或方括号时被误解析为非法 BBCode 标签导致文字吞没。
4. **1000 条固定容量环形内存缓冲 (`dump()` / `clear()`)**：
   - 内部通过 `_entries: PackedStringArray` 维护最近 `1000` 条通过级别过滤的纯文本日志（超出上限时 FIFO 淘汰最旧条目）。
   - 发生严重错误或玩家提交反馈时，调用 `App.logger.dump()` 即可一键导出完整的带时间戳历史日志上下文。
5. **未初始化静态保底机制 [`RawLog.write`](../../core/types/raw_log.gd)**：
   - 在 `App.bootstrap()` 尚未完成或位于禁止访问 `App.xxx` 的 `core/` 与 `servers/` 底层脚本中，统一调用静态方法 `RawLog.write(LogLevel.WARN, "Tag", "Message")` 输出染色日志，严禁跨边界引用 `FrameworkLogger`。

---

## 二、 使用范式

```gdscript
# 1. 标准业务与模块分级日志输出，严禁裸写 print()
App.logger.debug("Network", "Sending request to /v1/profile...")
App.logger.info("Scene", "Entered target scene")
App.logger.warn("Storage", "Primary save missing, falling back to .bak")
App.logger.error("Audio", "Failed to load audio stream: %s" % path)

# 2. 崩溃或错误上报时导出最近 1000 条历史日志快照
var log_snapshot: String = App.logger.dump()

# 3. 启动早期或内核层的无实例静态保底输出
RawLog.write(LogLevel.INFO, "Boot", "Kernel initialization started.")
```
