# 《偃师》场景技术美术规范

> 遵循通用红线 [`02_tech_spec.md`](../../design/art/02_tech_spec.md)、视觉定调 [`style_spec.md`](style_spec.md) 与资产仓库 [`_doc_assets.md`](../../../src/assets/_doc_assets.md)，确立 **Godot 4 + PC / Mobile 双端 Hybrid Environment Rendering** 技术路线。

---

## 一、 双端性能红线与场景资产预算

| 端别 | 分辨率 | 帧率 | 单帧耗时 | DrawCall | 显存 |
| :--- | :--- | :---: | :---: | :---: | :---: |
| Desktop (PC / Steam) | `1920×1080` | `>= 120 FPS` | `<= 8.3 ms` | `<= 250` | `<= 1.5 GB` |
| Mobile (iOS / Android) | `1920×1080` | `>= 60 FPS` | `<= 16.6 ms` | `<= 100` | `<= 512 MB` |

| 资产分级 | 三角面上限 | 材质槽 | 贴图上限 | 适用对象 |
| :--- | :---: | :---: | :---: | :--- |
| **Hero 地标** | `<= 6,000` | `<= 2` | `2048×2048` | 白石祭台、雕花窗扇、拔步床、核心交互器物 |
| **B-Tier 古建模块** | `<= 1,500` | `<= 2` | `1024×1024` | `4.0×3.6m` 墙体、梁柱、屋檐、门扇、石阶地面 |
| **C-Tier 小件道具** | `<= 400` | `1` | `512×512` | 桌椅、烛台、铜镜、木匣、花瓶、纸灯笼、白幡 |

---

## 二、 Hybrid Environment Rendering 渲染架构

采用 **「三维主场景 + 轻量 NPR + 二维远景融合」**，NPR 仅对已有手绘材质与实时光照做风格化修正，不重定义整体外观：

| 渲染层级 | 使用范围 | 核心职责与技术约束 |
| :--- | :--- | :--- |
| **Layer 01 · 3D Environment** | 近景、中景 | 建筑、院落、室内结构与道具三维几何，保证第三人称自由走动与交互 |
| **Layer 02 · Hand-painted Material** | 近景、中景 | 手绘 `Albedo` (`sRGB`) + `Normal` + `ORM` (`R=AO, G=Roughness, B=Metallic`)，按需加 `Emission`；禁照片级噪点 |
| **Layer 03 · Lightweight NPR** | 全局辅助 / 局部 | 结合主光、环境色与固有色做阴影色相偏移（禁死板叠蓝或纯黑乘算）及特殊机制表现 |
| **Layer 04 · 2D Background** | 远景 | 2D 水彩天空盒、远山、湖岸卡片与窗外分层远景，强化电影空气纵深 |
| **Final Composition** | 全局后处理 | `ACES/Filmic` 调色、克制 Bloom、环境雾与轻暗角；Mobile 限单主光实时阴影并降级 SSAO/DOF |

### 模块化 Shader 拆分（严禁巨型单 Shader）
| 优先级 | Shader 模块 | 核心功能 |
| :---: | :--- | :--- |
| **P0** | `Environment Base` / `Stylized Shadow` | 基础手绘材质响应 + 结合主光/环境色/固有色的阴影色相偏移（`shd_common_scene_cel`） |
| **P1** | `Soft Toon` / `Rim Lighting` | 柔和阶梯明暗过渡 + 夜景/窗边/逆光局部轮廓边缘光 |
| **P1** | `Atmospheric Fog` / `Background Card` | 空间纵深环境雾 + 远景分层水彩卡片 |
| **P2** | `Watercolor Water` / `Memory Mist` | 水彩湖面倒影波纹（`shd_common_water_lake`）+ 记忆黑雾虚影（`shd_common_memory_ghost`） |

### 核心光照预设与研发顺序
- **光照预设**：建立 **日间**（暖白/淡蓝灰/清透）、**黄昏**（橙黄/冷紫灰/怀旧）、**冷月**（冷白/靛蓝/清冷）、**残烛**（暖橙/蓝紫/神秘）四套基线预设，并预留《偃师》剧情态 **赤月**（暗红/墨紫/压迫）。
- **分阶段研发顺序**：`P0` 基础场景资产与手绘材质 ➔ `P1` 轻量 NPR 与光照预设 ➔ `P2` 二维远景融合与特殊机制。**先跑通 1 个小型中式庭院/厢房 Demo 验证目标观感，再按需沉淀拆件、材质、Shader 与灯光细则子文档。**

---

## 三、 Blender ➔ Godot 4 导出与 `src/assets/` 分包

- **Blender 导出契约**：`1 Unit = 1.0 m` 应用缩放、`-Y` 对齐 Godot `+Z`、仅导出 `01_Export_Hierarchy` 集合、开启 `export_tangents=true`、合理配置 LOD 与合批材质槽。
- **灵活分包切片（对齐 `R14`）**：
  - `src/assets/common/`（随底包 `base.spck` 下发）：跨副本通用 Shader、雾效/火光/丝线特效、公用基础材质。
  - `src/assets/ch01_yanshi/`（声明独立 `pack.json`）：《偃师》御史府公共古建套件、Hero 地标、道具、贴图与场景音频。

---

## 四、 场景出库验收红线

1. **风格统一**：角色与环境共享同一套色彩体系与冷暖光照响应，无写实/卡通割裂感。
2. **光影叙事**：主光方向明确，各光照预设与赤月剧情态切换稳定、阴影色彩合理。
3. **空间纵深**：前/中/远景层次清晰，第三人称镜头穿行无穿模遮挡。
4. **后处理克制**：Bloom、雾效与暗角不破坏主体固有色与交互点辨识度。
5. **合规与预算**：100% 通过 `R14` 命名字法与 PC/Mobile 双端 DrawCall、透明材质及显存预算。
