# Framework · Display

> 全局显示设备管理、六层画布舞台托管、防越界窗口状态机与异形屏安全区逆矩阵投影服务，公开门面为 [`DisplaySystem`](display_system.gd)，通过 `App.display` 访问。

```text
src/framework/device/display/
|-- _doc_display.md
`-- display_system.gd
```

## 核心职责

- **六层标准画布舞台**：统一托管 `BACKGROUND`、`MAIN`、`POPUP`、`TOAST`、`TOP`、`CURSOR` 六层 `CanvasLayer`。
- **防越界窗口状态机**：支持窗口化、无边框窗口、全屏与独占全屏幂等切换，窗口化修改分辨率时自动钳制在当前显示器可用工作区内并居中。
- **异形屏安全区逆矩阵投影**：基于根视口逆变换精确映射逻辑画布安全区，变更时发射 `safe_area_changed` 信号。
- **渲染管线互斥守卫**：管理 `msaa_2d`、`msaa_3d`、`scaling_3d_scale` 与零尺寸折叠视口自动休眠保护。
