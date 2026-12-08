# Framework · Cursor

> 全局鼠标指针五层交互状态栈裁决、高分屏硬件光标缩放与窗口锁边服务，公开门面为 [`CursorSystem`](cursor_system.gd)，业务层通过 `App.cursor` 访问。

```text
src/framework/device/cursor/
|-- _doc_cursor.md
|-- cursor_system.gd
|-- types/
|   |-- cursor_shape_type.gd
|   |-- cursor_style_entry.gd
|   `-- cursor_theme_config.gd
`-- internal/
    |-- cursor_state_resolver.gd
    `-- cursor_pointer_driver.gd
```

## 核心设计机制

1. **状态裁决与指针渲染正交分离**：
   - [`CursorStateResolver`](internal/cursor_state_resolver.gd) 按强锁覆盖栈、界面控件自动嗅探、世界物体悬停、输入上下文与全局兜底五层漏斗裁决当前形状与按压态。
   - [`CursorPointerDriver`](internal/cursor_pointer_driver.gd) 在高分屏自适应缩放硬件光标与顶层画布软件动态光标之间互斥切换。
2. **纯粹设备边界**：框架启动默认保持操作系统原生光标，业务层按需通过 [`CursorThemeConfig`](types/cursor_theme_config.gd) 资源注入美术贴图，框架内不含硬编码画图或粒子特效。
3. **手柄隐藏与失焦解锁**：监听 [`EventBus`](../../runtime/autoload/event_bus.gd) 设备与焦点事件，切入手柄自动隐藏指针，失焦或暂停立即释放窗口边界锁定。
