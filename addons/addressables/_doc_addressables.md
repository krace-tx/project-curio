# Addon · Addressables

> 单目录自包含拖拽式 Godot 4.7 逻辑寻址与分包生命周期管理插件。
> 将业务源码目录结构与交付分包拓扑彻底解耦，提供顶栏可视化分组面板、跨包隐式依赖审计与一键抽离、三态运行模拟，以及原生 `.pck` 与 `Shield` 加密 `.spck` 双打包后端。

```text
addons/addressables/
|-- _doc_addressables.md
|-- plugin.cfg
|-- plugin.gd
|-- schema/
|   |-- addressable_enums.gd
|   |-- addressable_entry.gd
|   |-- addressable_group.gd
|   |-- addressable_settings.gd
|   `-- addressable_ref.gd
|-- runtime/
|   |-- addressable_catalog.gd
|   |-- addressable_handle.gd
|   `-- addressables.gd
|-- builder/
|   |-- addressable_catalog_compiler.gd
|   |-- addressable_analyzer.gd
|   |-- addressable_auto_grouper.gd
|   |-- addressable_pck_backend.gd
|   `-- addressable_shield_backend.gd
`-- editor/
	|-- addressable_editor_i18n.gd
	|-- addressable_editor_theme.gd
	|-- addressable_export_plugin.gd
	|-- addressable_inspector_proxy.gd
	|-- addressable_ref_inspector.gd
	|-- addressable_fs_context_menu.gd
	|-- addressable_group_tree.gd
	|-- addressable_detail_drawer.gd
	|-- addressable_build_dialog.gd
	`-- addressable_workspace_view.gd
```

---

## 一、 核心架构职责

| 分层目录 | 核心类 | 职责说明 |
| :--- | :--- | :--- |
| `schema/` | [`AddressableGroup`](schema/addressable_group.gd)、[`AddressableEntry`](schema/addressable_entry.gd)、[`AddressableRef`](schema/addressable_ref.gd) | 定义分组交付阶段、代码权限、UID 绑定规则及检视器零硬引用弱寻址资源 |
| `runtime/` | [`Addressables`](runtime/addressables.gd)、[`AddressableCatalog`](runtime/addressable_catalog.gd)、[`AddressableHandle`](runtime/addressable_handle.gd) | 提供三态模拟、依赖拓扑展开、并发单飞加载、节点退树自动释放与纯资源分包热卸载 |
| `builder/` | [`AddressableCatalogCompiler`](builder/addressable_catalog_compiler.gd)、[`AddressableAnalyzer`](builder/addressable_analyzer.gd)、[`AddressableAutoGrouper`](builder/addressable_auto_grouper.gd) | 自动推导目录分包拓扑、编译 `runtime_catalog.json` 与 `slice_plan.json`、审计跨包类名与资源依赖并自动闭合 |
| `editor/` | [`AddressableWorkspaceView`](editor/addressable_workspace_view.gd)、[`AddressableFsContextMenu`](editor/addressable_fs_context_menu.gd) | 编辑器顶栏可视化主工作区、文件树拖拽与右键入组、属性检视器逻辑键选择器与导出门禁 |

---

## 二、 导出裁剪与宿主框架桥接

- **零外部业务耦合**：本插件内部零 `src/framework` 或 `src/app` 引用，可单目录拖拽至任意 Godot 4.7 工程直接运行。
- **发布态最小裁剪**：在 [`.exportignore`](../../.exportignore) 中剥离 `addons/addressables/editor/`、`addons/addressables/builder/` 与 `res://addressables/groups/`，仅随底包保留 `schema/`、`runtime/` 与编译后的 `res://addressables/runtime_catalog.json`。
- **宿主钩子注入**：在具备自研网络热更与加密 VFS 的宿主工程中，启动期调用 `Addressables.configure_hooks` 注入分包下载挂载、纯资源包解挂与底层资产缓存回调即可无缝接管。
