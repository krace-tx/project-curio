# Scene (场景流转与 6 阶段资产编排)

## 核心

统一管理顶层页面的路由、压栈（Push）、出栈（Pop）、替换（Replace）、静默预加载与转场期内存水位调度。
以一条**数据驱动的单主干 6 阶段确定性管线（[`ScenePipeline`](internal/scene_pipeline.gd)）**统一覆盖轻量 2D 界面流式切屏与重型 2.5D/3D 舞台加载，彻底消除新旧重型场景共存引发的双倍显存峰值、异步进场画面裸露闪烁与转场补间期 GC 掉帧。

---

## 细节

- **单主干 6 阶段确定性管线 (`ScenePipeline`)**：
  1. **Stage 1 · 前置预检与退场减负**：同步校验目标路径存在性，引用计数加锁 `Layer = 105` 防误触护盾，立即取消上一轮残余的 Stage 6 尾帧任务，并调用旧场景 `_on_prepare_exit(ctx)` 收起浮层或提前停用重型视频解码器。
  2. **Stage 2 · 加载序分流门 (`SceneLoadOrder`)**：
     - `STAGED_LOAD_FIRST`（默认隐身先载后卸）：冻结旧场景帧逻辑并保留当前实时画面垫底；
     - `UNLOAD_FIRST_SNAPSHOT`（净底图先卸后载削峰，含 3D 世界时 `AUTO` 自动升级）：在 `Layer = 98` 零暗场抓拍当前 `Viewport` 末帧净底图托底，暂存旧栈帧 `{path, params}` 回滚快照，立即执行旧场景 `_on_exit()`、销毁节点树并解绑资产租约（按需执行 `PURGE_UNDER_SHIELD` 清退非钉住缓存），将内存峰值严格压制为单场景体量。
  3. **Stage 3 · 四段加权加载与隐身入树 (`SceneLoadPhase`)**：
     - 同步启动按需瞬态 [`BaseSceneLoadingOverlay`](base_scene_loading_overlay.gd) 会话（默认 `<200ms` 静默不显影防闪烁，超时平滑淡入 `Layer = 102`）；
     - 自动采样并自适应权重归一合成四段真实进度：`SCENE_LOAD`（主场景线程加载）➔ `ASSET_PRELOAD`（`_get_preload_assets` 并发预载 + 栈帧引用计数 `Pin` 租约登记）➔ `SHADER_WARMUP`（[`BaseScopeWarmer`](../../core/lifecycle/base_scope_warmer.gd) 分片激活作用域与分帧预热）➔ `SCENE_ENTER`（`mount_cloaked` 隐身入树执行 `_on_enter` + 可选 `report_enter_progress` + 1 帧排版就绪）；
     - **先卸后载异常自愈**：若 `UNLOAD_FIRST_SNAPSHOT` 在卸载旧场后遭遇新场景解码或根节点校验失败，自动依据回滚快照重实例化恢复原栈顶场景并安全撤罩。
  4. **Stage 4 · 揭幕首帧与流式过渡**：解除新场景隐身，在第 0 帧同步触发新场景 `_on_reveal()` 启动面板错峰入场；若瞬态遮罩已显影则补齐 `300ms` 最短驻留后平滑淡出并自动 `queue_free()` 即焚，否则执行 2D 成对补间（`CROSS_PUSH` / `CROSS_POP` / `DEPTH_ZOOM`）或 `CLEAN_PLATE` 净底图融切。
  5. **Stage 5 · 后置收尾门**：`STAGED_LOAD_FIRST` 替换模式下触发旧场景 `_on_exit()`、销毁节点并释放租约；`Push` 模式下对栈底旧场景执行无损显隐快照休眠并**保留其资产 `Pin` 租约**，确保 `Pop` 回退 `0ms` 无损还原。
  6. **Stage 6 · 帧率平稳空闲窗口 (`_post_nav_scope`)**：撤除防误触护盾恢复玩家交互，退让 1 帧确保揭幕帧提交 GPU 后，在可取消后台作用域内执行新场景 `_on_settled(ctx, token)` 静默预热及 `TRIM_AFTER_TRANSITION` 增量缓存修剪；一旦新切场请求入队立即取消退让。

- **转场画布层级序（与 `DisplaySystem` 严格咬合）**：
  - `Layer 98`：`CleanPlateLayer`（视口末帧净底图快照，通吃 2D `Control` 与 3D `Node3D` 舞台）；
  - `Layer 102`：`LoadingOverlayLayer`（按需瞬态挂载的 `BaseSceneLoadingOverlay`，转场结束即焚，平时零常驻节点）；
  - `Layer 105`：`ShieldLayer`（引用计数全透明防连点护盾，重入嵌套安全）；
  - `Layer 120`：`DisplaySystem.Layer.CURSOR`（自定义鼠标光标全程位于最顶层流畅响应）。

```text
src/framework/content/scene/
├── _doc_scene.md
├── base_scene_router.gd
├── base_scene.gd
├── base_scene_loading_overlay.gd
├── types/
│   ├── scene_transition_type.gd          # 视觉过渡类型 (AUTO / CROSS_PUSH / CROSS_POP / DEPTH_ZOOM / CLEAN_PLATE / NONE)
│   ├── scene_load_order.gd               # 加载先后顺序策略 (AUTO / STAGED_LOAD_FIRST / UNLOAD_FIRST_SNAPSHOT)
│   ├── scene_memory_policy.gd            # 分级内存回收策略 (KEEP_WARM / TRIM_AFTER_TRANSITION / PURGE_UNDER_SHIELD)
│   ├── scene_load_phase.gd               # 四段真实加载阶段枚举 (SCENE_LOAD / ASSET_PRELOAD / SHADER_WARMUP / SCENE_ENTER / READY)
│   ├── scene_transition_context.gd       # 只读转场上下文快照 (SceneTransitionContext)
│   └── scene_nav_options.gd              # 导航调度选项与预设工厂 (default_options / heavy_stage / fast_return / clean_slate)
└── internal/
    ├── scene_router.gd
    ├── scene_stack.gd
    ├── scene_pipeline.gd
    ├── scene_asset_coordinator.gd
    ├── scene_overlay_driver.gd
    └── scene_transition.gd
```

---

## 样例

```gdscript
# 1. 常规轻量界面切换（100% 兼容原签名，默认 STAGED_LOAD_FIRST + KEEP_WARM）
var res := await App.scene.replace(SceneCatalog.LOBBY)

# 2. 进入重型大关卡（传入按需瞬态遮罩路径：<200ms 静默流式，超时平滑展示四段真实进度，揭幕后自动销毁）
var nav_opts := SceneNavOptions.heavy_stage(OverlayCatalog.STAGE_LOADING, loading_params)
await App.scene.replace(SceneCatalog.ARENA_STAGE, stage_params, SceneTransitionType.AUTO, nav_opts)

# 3. 退出重型舞台极速返回大厅（0ms 净底图定格 -> 立即销毁旧舞台削减双倍内存峰值 -> 0.14s 融切 -> 落定后修剪冷缓存）
await App.scene.replace(SceneCatalog.LOBBY, return_params, SceneTransitionType.CLEAN_PLATE, SceneNavOptions.fast_return())
```
