# Framework · Scene

> 顶层场景栈路由与多阶段无黑幕切场系统，公开入口为 [`SceneRouter`](scene_router.gd)、[`BaseScene`](base_scene.gd) 与 [`BaseSceneLoadingOverlay`](base_scene_loading_overlay.gd)。

```text
src/framework/content/scene/
|-- _doc_scene.md
|-- scene_router.gd
|-- base_scene.gd
|-- base_scene_loading_overlay.gd
|-- types/
|   |-- scene_nav_options.gd
|   |-- scene_transition_type.gd
|   `-- scene_transition_context.gd
`-- internal/
    |-- scene_stack.gd
    |-- scene_pipeline.gd
    |-- scene_asset_coordinator.gd
    |-- scene_overlay_driver.gd
    `-- scene_transition.gd
```

## 核心流程

1. **加载顺序分流**：[`SceneNavOptions`](types/scene_nav_options.gd) 内置 `LoadOrder`、`MemoryPolicy` 与 `LoadPhase` 枚举，支持隐身先载后卸与抓拍净底图先卸后载削峰。
2. **三段加权进度与瞬态遮罩**：自动聚合主场景加载、预声明依赖并发预载与隐身 `_on_enter` 进度，默认低于延迟阈值时静默切屏，超时才平滑浮现遮罩并在揭幕后即焚销毁。
3. **栈级资产租约与错峰修剪**：`Push` 栈底场景休眠期间保留资产钉住租约，转场落定退让一帧后再于可取消后台作用域执行增量修剪。
4. **场景前置依赖注入**：`set_scene_injector` 在新场景入树或直跑 `bind` 后、触发 `_on_enter` 前自动回调顶层模块装配器，按具体场景类型显式注入最小所需依赖。
