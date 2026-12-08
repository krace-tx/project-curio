class_name CursorThemeConfig
extends Resource

## 鼠标光标主题样式配置资源。
##
## 定位：归属 framework/device/cursor/types，定义语义光标形状样式表、高分屏缩放策略与软硬件渲染偏好。
## 核心流程：由业务层通过 .tres 资源配置并注入 App.cursor.set_theme -> 供 CursorPointerDriver 按形状与高分屏倍率查询采样。
## 依赖边界：继承 Resource，仅依赖 CursorStyleEntry 与 CursorShapeType，不含任何程序化像素绘制或粒子特效逻辑。

#region Exports
## 各语义形状对应的视觉样式条目列表。
@export var styles: Array[CursorStyleEntry] = []
## 是否根据当前窗口分辨率与设计分辨率比例自动缩放硬件光标尺寸与热点。
@export var enable_dpi_scaling: bool = true
## 是否全局偏好使用顶层画布软件光标模式。
@export var prefer_software_cursor: bool = false
#endregion


#region Lookup API
## 查找指定语义形状的样式条目，未配置时回退至默认形状条目。
func get_style(shape: int) -> CursorStyleEntry:
	var fallback: CursorStyleEntry = null
	for entry: CursorStyleEntry in styles:
		if entry == null:
			continue
		if int(entry.shape) == shape:
			return entry
		if entry.shape == CursorShapeType.Shape.DEFAULT and fallback == null:
			fallback = entry
	return fallback
#endregion
