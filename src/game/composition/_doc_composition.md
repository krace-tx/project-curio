# Game · Composition 顶层组合根

> 归属 `src/game/composition/`，是全工程唯一同时可见 [`src/framework/`](../../framework/_doc_framework.md)、[`bootstrap/`](../bootstrap/_doc_bootstrap.md)、[`ui/`](../ui/_doc_ui.md)、[`services/`](../services/_doc_services.md)、[`router/`](../router/_doc_router.md) 与 [`scenes/`](../scenes/_doc_scenes.md) 的显式装配层。

```text
src/game/composition/
|-- _doc_composition.md
|-- cross_domain_wiring.gd
|-- game_assembler.gd
|-- game_manifest.gd
`-- game_manifest.tres
```

## 核心流程

1. **显式资源绑定**：[`game_manifest.tres`](game_manifest.tres) 派生自 [`BaseAppManifest`](../bootstrap/types/base_app_manifest.gd) 并挂载至 [`boot_config.tres`](../bootstrap/configs/boot_config.tres)，漏配清单在冷启阶段直接熔断。
2. **纯构造依赖注入**：[`GameAssembler`](game_assembler.gd) 按确定性顺序构造 [`UIHost`](../ui/ui_host.gd)、[`services/`](../services/_doc_services.md) 常驻业务服务与 [`GameRouter`](../router/game_router.gd)，全程零字典反射容器、零新增 Autoload。
3. **集中横切联线**：[`CrossDomainWiring`](cross_domain_wiring.gd) 统一绑定系统返回键优先级裁决与跨服务领域事件，停机时对称断开全部订阅。
4. **场景前置注入与逆序停机**：通过 `App.scene.set_scene_injector` 在场景 `_on_enter` 前按具体类型注入最小依赖，并向 [`App`](../../framework/runtime/autoload/app.gd) 注册前置逆序停机钩子。
5. **分包红线**：严禁静态引用按需分包 `src/game/gameplay/<mode_id>/` 内部脚本或场景，局内舞台统一面向常驻基类 [`BaseGameplayStage`](../gameplay/core/base_gameplay_stage.gd) 注入窄宿主句柄。
