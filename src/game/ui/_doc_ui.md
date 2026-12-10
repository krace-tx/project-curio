# Game · UI 通用界面宿主母版

> 归属 `src/game/ui/`，复用 [`DisplaySystem`](../../framework/device/display/display_system.gd) 的 `POPUP` 与 `TOAST` 画布层，提供零具体玩法题材的模态弹窗栈管理与 UI 输入上下文自动门控。

```text
src/game/ui/
|-- _doc_ui.md
|-- base_modal_view.gd
`-- ui_host.gd
```

## 核心成员与约束

- [`BaseModalView`](base_modal_view.gd)：通用模态弹窗基类，内置 `TaskScope` 生命周期作用域与 `close_on_back` 物理返回键开关。
- [`UIHost`](ui_host.gd)：管理模态弹窗入栈、返回键出栈销毁，并在模态栈非空期间自动向 [`BaseInputSystem`](../../framework/device/input/base_input_system.gd) 压入 `InputContextType.Context.UI` 阻断底层玩法输入。
- **边界约束**：仅依赖 [`src/framework/`](../../framework/_doc_framework.md)，严禁反向引用 `bootstrap / composition / router / services / gameplay / scenes / widgets`。
