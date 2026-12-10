# Assets 运行时美术与媒体资产仓库

> 归属顶层独立资产域 `src/assets/`，与 [`src/game/`](../game/_doc_game.md) 业务代码解耦，由 [`addons/addressables`](../../addons/addressables/_doc_addressables.md) 集中纳管分包切片规则与逻辑寻址，源码目录保持零分包配置污染。

---

## 一、 目录拓扑与寻址分包策略

`Addressables` 与 `shield-cli slice` 通过 [`res://addressables/slice_plan.json`](../../addressables/_doc_addressables.md) 决定资产归属的 `.spck` 分包；未纳入按需分组的资产默认打入底包 `base.spck`。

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
└── <bundle>/                                   # 场景、章节、DLC 或专题纯媒体资产目录
	├── models/
	├── textures/
	└── ...
```

---

## 二、 硬性规范与 `R14` 门禁约束

1. **命名规范**：文件必须放在标准媒介容器内，采用全小写 `snake_case` 且不超过 64 字符，格式为 `<prefix>_<domain>_<subject>.<ext>`，其中 `<domain>` 对齐所属资产域目录名，禁止出现 `final`、`new`、`old`、`copy`、`tmp`、`temp`、`bak`、`backup`、`test`、`v1` 等禁用词。
2. **源产分离**：`.blend`、`.spp`、`.psd`、`.py` 等 DCC 源工程由外部工作区托管，严禁进入 `src/assets/`。
3. **零脚本与零配置纯度**：`src/assets/` 严禁存放 `.gd` 脚本或旧式 `pack.json` 分包文件。
4. **跨包与分层防火墙**：
   - `src/framework/`、`src/game/bootstrap/`、`src/game/composition/` 与 `src/game/services/` 严禁静态引用 `src/assets/` 内资产。
   - 按需分包之间仅允许静态依赖 `boot` 基础包或 `AddressableGroup.dependencies` 显式声明的上游分包资产。
