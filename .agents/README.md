# Godot 4 游戏工程 · Agent 自定义体系与 Skill Wiki

本目录遵循 **Google Antigravity Customization System** 规范，维护项目专属技能库、架构知识索引与确定性自动化质量门禁。

---

## 目录组织结构

```text
.agents/
├── README.md                                  # Agent 自定义体系总览
└── skills/                                    # 项目专属技能库
    ├── framework-aware/                       # 框架感知编码与 R01~R21 合规门禁
    │   ├── SKILL.md                           # 技能入口与门禁速查
    │   ├── references/
    │   │   ├── keyword_matrix.md              # 关键词到活文档路由矩阵
    │   │   ├── architecture_rules.md          # 方案 C 三层单向依赖与内核命名铁律
    │   │   ├── module_and_doc_design.md       # 核心五域、服务三段与活文档蓝图
    │   │   └── verification_checklist.md      # 编码前中后自查清单
    │   ├── examples/
    │   │   └── code_patterns.md               # 核心内核、服务 DI 与业务模块正反范式
    │   └── scripts/
    │       ├── check_compliance.py            # R01~R21 架构合规与编译门禁入口
    │       └── check_syntax.gd                # Godot Headless 全量静态类型编译扫描器
    ├── code-acceptance/                       # 代码质量与架构验收闭环
    ├── blender-pipeline/                      # 3D 角色与道具 Blender 生产及 GLB 出库管线
    ├── game-audio-pipeline/                   # 游戏音乐音效 AI 生产与母带交付管线
    ├── godot-scene-pipeline/                  # Godot 4 声明式场景装配与多模态验收管线
    └── spine-character-pipeline/              # 2.5D Spine 角色自动化生产与门禁管线
```

---

## 核心设计理念：渐进式披露

1. **第一层 Frontmatter**：默认仅读取各技能 `SKILL.md` 头部元信息按语义触发。
2. **第二层 `SKILL.md`**：激活后加载轻量导航与判定流。
3. **第三层 `references/` 与 `examples/`**：按需点对点读取规范分册与代码范式。
4. **第四层 `scripts/`**：通过确定性脚本校验 `R01 ~ R21` 合规性、Godot Headless 静态类型编译与资产几何指标。

---

## 快速自测

```bash
python3 .agents/skills/framework-aware/scripts/check_compliance.py
```
