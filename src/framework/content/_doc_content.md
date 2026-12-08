# Content · 静态资产寻址、装载管线与场景路由域

> 专职管理静态资源、外部图像与分包安全进出内存及场景树生命周期切换，单向依赖 `core/` 与 `platform/`，零音视频播控与具体渲染耦合。

| 子模块 | 公开入口 | 核心职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `asset/` | [`BaseAssetSystem`](asset/base_asset_system.gd)、[`ImageCodec`](asset/image_codec.gd) | 多线程资源并发合并加载、字节预算 LRU 缓存、Pin 租约与图像魔数编解码 | [`_doc_asset.md`](asset/_doc_asset.md) |
| `patch/` | [`BasePatchSystem`](patch/base_patch_system.gd) | 远端清单验签、`.spck` 分包断点续传与挂载调度，具体热更机制待后续专项重审 | [`_doc_patch.md`](patch/_doc_patch.md) |
| `scene/` | [`BaseSceneRouter`](scene/base_scene_router.gd)、[`BaseScene`](scene/base_scene.gd) | 重入安全导航队列、场景栈引用计数租约、隐身装配无黑幕转场与错峰内存修剪 | [`_doc_scene.md`](scene/_doc_scene.md) |
