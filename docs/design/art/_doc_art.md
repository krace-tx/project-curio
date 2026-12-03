# 通用美术总纲

## 工序流
1. **需求与规划**：`01 分析需求` ➔ `02 确认需求` ➔ `03 评估任务` ➔ `04 拆解任务` ➔ `05 任务排序`
2. **概念与清单**：`06 概念与思路` ➔ `07 列举清单` ➔ `08 平面空间概念` ➔ `09 物品概念设计`
3. **白模与制作**：`10 搭建白模` ➔ `11 制作物品`
4. **装配与验收**：`12 场景装配` ➔ `13 灯光叙事` ➔ `14 交互测试` ➔ `15 验收`

## 模板索引
- [`01_style_spec.md`](01_style_spec.md)：视觉风格规范通用模板
- [`02_tech_spec.md`](02_tech_spec.md)：技术美术红线通用模板
- [`03_scene_workflow_template.md`](03_scene_workflow_template.md)：单场景十五步通用工序模板

## 工程边界
- UI 控件、锚点与画布层级以 [`../ui/_doc_ui.md`](../ui/_doc_ui.md) 为准。
- 资产容器、分包切片与命名正则遵循 [`../../godot_coding_standards.md`](../../godot_coding_standards.md) 及 [`../../../src/assets/_doc_assets.md`](../../../src/assets/_doc_assets.md) 的 `R14` 规则。
- 外部 DCC 源工程不进入 Godot 运行时分包，裁剪策略见 [`../../deployment/_doc_deployment.md`](../../deployment/_doc_deployment.md)。
