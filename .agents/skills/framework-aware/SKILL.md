---
name: framework-aware
description: >-
  框架与 Game 八层业务架构编码规范技能。涉及 src/framework、src/assets、src/game、addressables 分包配置、EnvRegistry 环境预设、App.xxx 门面、StorageItem 沙盒持久化或 _doc_*.md 文档修改时触发，执行文档检索与 R01~R21 合规校验。
---

# 框架感知与架构治理

## 一、参考索引

| 文档 | 用途 |
| :--- | :--- |
| [references/keyword_matrix.md](references/keyword_matrix.md) | 关键词到 `_doc_*.md` 的必读路由表 |
| [references/architecture_rules.md](references/architecture_rules.md) | 六域单向 DAG、按需抽象门面与 `Addressables` 四象限分包红线 |
| [references/module_and_doc_design.md](references/module_and_doc_design.md) | 框架双形态子系统、`Core` 八子域、`EnvRegistry` 与活体文档蓝图 |
| [references/verification_checklist.md](references/verification_checklist.md) | 编码前中后自查项 |
| [examples/code_patterns.md](examples/code_patterns.md) | 内核直呼、编解码加密、服务构造注入、沙盒实体与寻址加载范式 |

## 二、执行流程

1. 按 [references/keyword_matrix.md](references/keyword_matrix.md) 检索并阅读目标模块 `_doc_*.md`。
2. 遵循静态类型、按需门面与行数预算编码，同步维护 `_doc_*.md` 与 `##` 注释。
3. 执行门禁校验确保零报错、零警告：

```bash
python3 .agents/skills/framework-aware/scripts/check_compliance.py
```

## 三、R01 ~ R21 门禁速查

| ID | 校验项 | 约束 |
| :--- | :--- | :--- |
| `R01` | 网络门面 | 统一 `App.net`，禁用 `App.network` |
| `R02` | 编解码路径 | 统一 `src/framework/core/codec/` |
| `R03` | 视频容器 | 统一 `assets/videos/` |
| `R04` | 框架目录 | 禁遗留 `framework/servers/` 或 `core/{types,object,io}/` |
| `R05` | 显示与视频纯度 | `device/display/` 与 `media/video/` 零业务弹窗与遮罩 |
| `R06` | 拓扑与清单 | 锁定六域加 `runtime`、`core` 八子域与 `assets/game/test`，拦截 `pack.json` 与 `mod.json` |
| `R07` | 纯净边界 | `src/framework/` 与通用 `addons/` 零业务路径与项目名泄漏 |
| `R08` | 显式注入 | 六大领域内部零 `App.xxx` 调用 |
| `R09` | 依赖清单 | 17 大常驻服务主类声明 `MODULE_ID` / `REQUIRED_MODULES` / `OPTIONAL_MODULES` |
| `R10` | 私有隔离 | 外部严禁引用 `framework/**/internal/` 私有类 |
| `R11` | 内核命名 | 禁用 `*Utils` / `*Helper` / `*Ops` 后缀 |
| `R12` | 静态编译 | Godot Headless 全量 `.gd` 编译 0 Error、0 Warning |
| `R13` | 日志规范 | `src/` 禁用 `print()`，统一 `App.logger` |
| `R14` | 资产治理 | 媒体资产归 `src/assets/` 并由 `addressables/groups/` 切片；`framework/`、`game/{bootstrap,composition,services}/` 零资产引用 |
| `R15` | 类名直呼 | 已声明 `class_name` 的脚本禁用 `preload`/`load` 别名 |
| `R16` | 沙盒持久化 | 业务层零裸 `"user://"`；仅 `src/game/services/<slice>/*_entity.gd` 调用 `StorageItem.for_config/for_save` |
| `R17` | 依赖防火墙 | 校验六域无环 DAG、`game` 八层单向分层、`internal/` 隔离与 `addressables/slice_plan.json` 跨包边界 |
| `R18` | 类名对齐 | `game` 类名与文件名 1:1 对齐，按需玩法包 `gameplay/<mode>/` 类名对齐模式前缀 |
| `R19` | 行数预算 | 有效代码行：装配壳 ≤ 140，普通脚本 ≤ 220，单函数 ≤ 55 |
| `R20` | 活体文档 | 必配 `_doc_<name>.md`，`runtime_catalog.json` 条目、文档链接与 `keyword_matrix.md` 路径全有效 |
| `R21` | 防目录枚举 | 除 `platform/io/sandbox_fs.gd` 外禁用裸 `DirAccess` 或 `ResourceLoader.list_directory` |
