---
name: code-acceptance
description: >-
  代码质量与架构验收技能。在代码评审、架构体检、命名规范核查、注释完备度评估或模块职责审查时触发，输出三维评分与分级整改清单。
---

# 代码验收

## 一、评分准则参考

- 架构方法名与契约 `30%`：[references/naming_and_api_rubric.md](references/naming_and_api_rubric.md)
- 注释完善度与信噪比 `25%`：[references/comment_quality_rubric.md](references/comment_quality_rubric.md)
- 模块职责与分包边界 `45%`：[references/responsibility_rubric.md](references/responsibility_rubric.md)

## 二、验收流程

1. **锁定范围**：目标目录、模块或 `--git-diff` 变更集。
2. **量化预审**：
   ```bash
   python3 .agents/skills/code-acceptance/scripts/audit_code_acceptance.py --target <路径>
   python3 .agents/skills/framework-aware/scripts/check_compliance.py
   ```
3. **语义复核**：通读目标脚本，核查方法副作用命名、公开契约 `##` 注释准确度、单文件职责单一性、过度设计痕迹及 `Addressables` 分包边界。
4. **裁决档位**：
   - `PASS`：总分 `>= 85`，无 `P0` 阻断项，合规门禁全绿。
   - `CONDITIONAL_PASS`：总分 `70 ~ 84`，无 `P0` 阻断项，含 `P1` 整改项。
   - `REJECT`：总分 `< 70`，或存在 `P0` 架构越权、跨包硬耦合与门禁报错。
5. **输出报告**：默认只评估不改代码，输出三维评分表、`P0 / P1 / P2` 带行号链接问题清单与职责热点结论。
