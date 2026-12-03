# Display 系统 (显示硬件控制、安全区与全局画布分层)

## 核心

提供游戏中显示设备管理、窗口/全屏状态机、分辨率钳制、宽高比拉伸策略（Stretch Mode & Aspect）、异形屏安全区（Notch Safe Area）逆矩阵投影以及五大全局画布分层（CanvasLayer）的统一门面（`App.display`）。

> **职责划分原则**：
> - `framework/servers/display` 即 `App.display` 只掌管有状态的显示设备与视口舞台系统：六大 `CanvasLayer` 挂载容器、窗口模式、分辨率钳制、宽高比拉伸、VSync 帧率上限与异形屏安全区几何投影；
> - 业务面板按组合方式按需调用 `App.display.apply_safe_area()` 或监听 `safe_area_changed`，框架不再强绑定视图基类。

---

## 细节

### 1. 全局显示与舞台门面 (`BaseDisplaySystem` / `DisplaySystem`)
- **六大标准 CanvasLayer 分层 (`App.display.get_layer`)**：
  - `BACKGROUND` (Layer 10)：动态背景、暗角。
  - `MAIN` (Layer 20)：HUD、主场景全屏 UI。
  - `POPUP` (Layer 30)：模态弹窗层、升级选卡、结算面板。
  - `TOAST` (Layer 40)：轻量飘字提醒、系统成就通知。
  - `TOP` (Layer 50)：全局 Loading 转圈、新手引导高亮、Debug 控制台。
  - `CURSOR` (Layer 120)：最高层自定义软件光标、星尘拖尾与点击波粒子伴生舞台。
- **窗口显示模式状态机 (`App.display.set_window_mode` / `toggle_fullscreen`)**：
  - 支持 `WINDOWED`、`BORDERLESS_WINDOWED`、`FULLSCREEN`、`EXCLUSIVE_FULLSCREEN` 四态切换，切回窗口化时自动恢复边框并居中。
- **分辨率钳制与多显示器居中 (`App.display.set_resolution` / `get_available_resolutions`)**：
  - 窗口化模式下自动将目标分辨率钳制在当前显示器可用工作区（扣除任务栏）内并居中，防止低分屏误设高分辨率导致窗口越界。
- **宽高比与拉伸策略 (`App.display.configure_stretch`)**：
  - 动态配置根窗口的 `content_scale_mode`、`content_scale_aspect`、设计基准尺寸与整体缩放倍率。
- **异形屏安全区与全局安全比例逆矩阵投影 (`App.display.get_safe_area_rect` / `apply_safe_area` / `set_safe_area_scale` / `set_lock_design_aspect`)**：
  - 移动端将物理屏幕刘海/手势条安全区与当前窗口矩形求交，再通过 `Viewport.get_final_transform().affine_inverse()` 逆矩阵映射回逻辑画布坐标（桌面端自动忽略操作系统任务栏工作区裁剪，避免全屏/贴边窗口底部出现灰边）。
  - 支持全局默认安全区缩放比例与全局默认设计宽高比锁定，变更时发射 `safe_area_changed` 信号供上层容器实时重排。
- **VSync、帧率与硬件诊断 (`App.display.set_vsync_mode` / `set_max_fps`)**：
  - 提供垂直同步、最大帧率上限、显示器刷新率、DPI 与高分屏缩放系数读写。
- **视口渲染管线原子控制与防崩保护**：
  - 提供 `msaa_2d`、`msaa_3d`、`screen_space_aa`、`scaling_3d_scale` 与 `canvas_texture_filter` 五组原子级渲染管线读写接口。
  - **非 1.0 三维倍率互斥保护**：当 `scaling_3d_scale != 1.0` 时自动排斥底层 `msaa_2d`，避免 Forward+ 管线出现 `resolve attachments` 帧缓冲附件不匹配错误；切回 `1.0` 时自动恢复用户设定值。
  - **内嵌窗口锁定与零尺寸退化守卫**：移动端、Web 与编辑器内嵌游戏页签下自动锁定物理窗口模式与尺寸变更；当内嵌视口折叠导致尺寸退化为零或非有限值时，自动挂起三维视口渲染与物理射线拾取，恢复可见尺寸后自动唤醒。
  - **幂等短路保护**：窗口模式、分辨率、VSync 与抗锯齿设置均内置当前值比对短路，若目标值未变则直接返回，杜绝底层操作系统窗口重建与交换链重复分配引发的主线程卡顿。

```text
src/framework/servers/display/
├── _doc_display.md           # 本文档
├── base_display_system.gd    # 显示与画布门面抽象基类 BaseDisplaySystem
└── internal/                     # 私有实现
    └── display_system.gd     # 显示控制与画布分层实现
```

---

## 样例

### 1. 切换窗口模式、分辨率与 VSync
```gdscript
# 切换无边框全屏或窗口化
App.display.set_window_mode(BaseDisplaySystem.WindowMode.WINDOWED)
App.display.set_resolution(Vector2i(1920, 1080), true)
App.display.set_vsync_mode(DisplayServer.VSYNC_ENABLED)
```

### 2. 获取画布层级与适配异形屏安全区
```gdscript
# 获取弹窗挂载层
var popup_layer := App.display.get_layer(BaseDisplaySystem.Layer.POPUP)

# 手动对自定义全屏容器应用异形屏安全区（锁定设计宽高比）
App.display.apply_safe_area($HUDRoot, true)
```
