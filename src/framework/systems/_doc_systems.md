# Systems · 跨项目有状态通用运行时机制域

> 承载剥离具体题材与美术后可跨项目复用的纯逻辑有状态运行时机制，仅允许消费 `core/` 与 `content/`，与 `platform/`、`media/`、`device/` 完全正交解耦。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `clock/` | [`ClockSystem`](clock/clock_system.gd) | 基于本地单调时钟校准的防改时权威时间戳与单调计时查询 | [`_doc_clock.md`](clock/_doc_clock.md) |
| `locale/` | [`LocalizationSystem`](locale/localization_system.gd) | 开放标准区域代码匹配回退、已加载语种探测与动态语言切换广播 | [`_doc_locale.md`](locale/_doc_locale.md) |
