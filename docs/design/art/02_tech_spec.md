# 02 · 技术美术红线模板

## 性能红线
| 端别 | 分辨率 | 帧率 | 单帧耗时 | DrawCall | 显存 |
| :--- | :--- | :---: | :---: | :---: | :---: |
| Desktop | `1920×1080` | >=120 FPS | <=8.3 ms | <=250 | <=1.5 GB |
| Mobile | `1920×1080` | >=60 FPS | <=16.6 ms | <=100 | <=512 MB |
| Web | `1280×720` | >=60 FPS | <=16.6 ms | <=80 | <=256 MB |

## 资产预算
| 分级 | 三角面上限 | 材质槽 | 贴图上限 |
| :--- | :---: | :---: | :---: |
| Hero 角色 | <=18,000 | <=4 | `2048×2048` |
| Hero 地标 | <=6,000 | <=2 | `2048×2048` |
| B-Tier 模块 | <=1,500 | <=2 | `1024×1024` |
| C-Tier 小件 | <=400 | 1 | `512×512` |

## 渲染与导出
- **着色渲染**：选定 `Linear` / `ACES` 与平台 `MSAA`，着色器前缀 `shd_<domain>_*`。
- **通道打包**：ORM 映射为 `R = AO`、`G = Roughness`、`B = Metallic`。
- **Blender 导出**：`1 Unit = 1.0 m` 应用缩放、`-Y` 对齐 Godot `+Z`、归入 `01_Export_Hierarchy`、骨骼 `ARM_*` 直连父级、开启 `export_tangents=true`。
- **R14 校验**：公共资产归 `src/assets/common/`，专题分包资产归 `src/assets/<bundle>/` 并由 `res://addressables/groups/` 集中编排切片，命名匹配 `^(mdl|tex|mat|shd|spn|ani|vfx|aud|ui)_[a-z0-9_]+\.[a-z0-9]+$`。
