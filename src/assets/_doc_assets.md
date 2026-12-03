# Assets 运行时美术与媒体资产仓库

> 归属顶层独立资产域 `src/assets/`，与 `src/features/` 业务代码解耦，支持按任意逻辑包自由放置 `pack.json` 执行 `.spck` 分包切片与热更新。

---

## 一、 目录拓扑与灵活分包策略

`shield-cli slice` 与 `App.patch` 通过**最长路径前缀匹配 `pack.json`** 决定资产归属的 `.spck` 分包；未落在任何 `pack.json` 子树内的资产默认打入底包 `base.spck`。

```text
src/assets/
├── _doc_assets.md                              # 本文档
├── common/                                     # 随底包或公共包下发的跨模块公共资产
│   ├── textures/                               # tex_ / spr_ / sht_ / atl_ / ui_ / btn_ / ico_ / fx_
│   ├── materials/                              # mat_ / ptc_
│   ├── shaders/                                # shd_
│   ├── themes/                                 # thm_ / sbx_
│   ├── fonts/                                  # fnt_
│   ├── models/                                 # mdl_ / skm_
│   ├── spines/                                 # spn_
│   ├── audio/{bgm,sfx,vox,amb}/                # bgm_ / sfx_ / vox_ / amb_
│   └── videos/                                 # vid_
└── <bundle>/                                   # 场景、章节、DLC 或专题资产包（可选声明 pack.json）
	├── pack.json                               # 可选：声明独立 .spck id / stage / dependencies
	├── models/
	├── textures/
	└── ...
```

---

## 二、 硬性规范与 `R14` 门禁约束

1. **命名规范（`R14`）**：文件必须放在标准媒介容器内，采用全小写 `snake_case`（≤ 64 字符），格式为 `<prefix>_<domain>_<subject>.<ext>`，其中 `<domain>` 对齐所属资产域/分包目录名（如 `src/assets/shrine/models/mdl_shrine_bell.glb`），禁止出现 `final`、`new`、`old`、`copy`、`tmp`、`temp`、`bak`、`backup`、`test`、`v1` 等禁用词。
2. **源产分离**：`.blend`、`.spp`、`.psd`、`.py` 等 DCC 源工程由外部工作区托管，**严禁进入 `src/assets/`**。
3. **零脚本纯度**：`src/assets/` 严禁存放任何 `.gd` 脚本（与代码逻辑彻底隔离）。
4. **跨包与分层防火墙**：
   - `src/framework/`、`src/app/boot/` 与 `src/features/*/domain|data/` 严禁静态引用 `src/assets/` 内资产。
   - 存在 `pack.json` 隔离的分包之间，仅允许依赖声明可达的 `boot` 包或 `dependencies` 显式声明的上游分包资产。
