# Features 游戏业务与玩法扩展域

> 归属 L2 游戏业务层，模板仅固定五大二级领域边界与跨模块契约规范，三级具体业务子模块留待具体游戏项目按需生长。

## 一、五大二级业务域切分

| 二级目录 | 分包归属 | 领域职责 | 详细文档 |
| :--- | :--- | :--- | :--- |
| `core/` | 常驻 `base.spck` | 跨玩法共享的局内通用内核，如属性聚合、战斗管线、实体控制基座与模式契约，零外部兄弟模块依赖 | [`_doc_core.md`](core/_doc_core.md) |
| `lobby/` | 常驻 `base.spck` | 局外常驻主城或大世界舞台、选关配装入口，通过 [`app/session`](../app/session/_doc_session.md) 发起对局 | [`_doc_lobby.md`](lobby/_doc_lobby.md) |
| `meta/` | 常驻 `base.spck` | 局外养成与商业系统容器，三级子模块按项目生长，局内战斗对其零依赖 | [`_doc_meta.md`](meta/_doc_meta.md) |
| `gameplay/` | 按需 `<id>.spck` | 可插拔局内玩法模式容器，由 `res://addressables/groups/` 统一编排分包归属 | [`_doc_gameplay.md`](gameplay/_doc_gameplay.md) |
| `content/` | 按需 `<id>.spck` | 关卡场景与角色怪物配表容器，由 `res://addressables/groups/` 统一编排分包归属 | [`_doc_content.md`](content/_doc_content.md) |

## 二、三级模块生长元规则

1. **专属 `api/` 通信门户**：各业务模块对外仅暴露自身 `api/` 子目录下的 `.gd` 契约脚本；`api/` 内部仅允许调度本模块子层与底座，严禁依赖任何其他兄弟业务模块。
2. **局内外纯数据交接**：`lobby`、`meta` 与 `gameplay`、`content` 之间通过 [`app/session`](../app/session/_doc_session.md) 的纯数据开局单与结算单解耦，支持断线重连直进与单局独立运行。
