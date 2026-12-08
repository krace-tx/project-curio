# 维度一 · 架构方法名与接口契约准则

## 一、文件与类名对齐契约

| 架构角色 | 文件名后缀 | 类名后缀 / 形态 | 语义约束 |
| :--- | :--- | :--- | :--- |
| 框架服务门面 | `base_<mod>_*.gd` 或 `<mod>_*.gd` | `Base<Mod>*` / `<Mod>*` | 多方契约使用 `@abstract Base*`，单实现叶节点直出根主类，零 `internal/` 泄露 |
| 场景主壳 | `*_screen.gd` / `*_stage.gd` | `<Mod>Screen` / `<Mod>Stage` | 薄装配壳，只连接生命周期、流与视图 |
| 模态弹窗 | `*_dialog.gd` | `<Mod>*Dialog` | 继承 `BaseDialog` |
| 哑视图 | `*_view.gd` | `<Mod>*View` | 仅做表现与向上发信号 |
| 编排流与步骤 | `*_flow.gd` / `*_step.gd` | `<Mod>*Flow` / `<Mod>*Step` | 编排异步流程，一任务一短脚本 |
| 写命令 | `*_cmd.gd` | `*Cmd` | 动词短语开头，表达明确状态变更意图 |
| 只读查询 | `*_query.gd` | `*Query` | 纯只读检索，禁止写盘或派发命令 |
| 纯函数规则 | `*_rule.gd` | `*Rule` | 无副作用纯计算与推导 |
| 领域实体与状态 | `*_entity.gd` / `*_store.gd` / `*_state.gd` | `*Entity` / `*Store` / `*State` | 数据边界清晰，区分持久化实体与瞬态视图状态 |
| ECBP 角色四元 | `*_actor.gd` / `*_blackboard.gd` / `*_brain.gd` / `*_capability.gd` | `<Mod>*Actor` 等 | 严格前缀对齐所属模块短名 |

## 二、方法命名语义红线

1. **异步后缀强制一致**：凡函数体内包含 `await` 且非引擎或基类生命周期钩子，方法名必须以 `_async` 结尾；不含 `await` 的同步函数禁止冠以 `_async`。
2. **公开与私有边界清晰**：内部辅助方法与信号回调一律前缀 `_`；公开方法仅暴露给外部协作方调用的稳定能力，禁止将内部步骤暴露为无下划线方法。
3. **动词精准匹配副作用**：
   - 只读查询：`get_*`、`find_*`、`has_*`、`is_*`、`can_*`、`list_*`、`resolve_*`、`compute_*`、`build_*`，严禁隐含写盘或修改全局状态。
   - 状态变更：`set_*`、`update_*`、`apply_*`、`save_*`、`load_*`、`reset_*`、`register_*`、`unregister_*`、`mount_*`、`uninstall_*`、`commit_*`、`dispatch*`。
   - 生命周期与绑定：`attach`、`detach`、`dispose`、`configure`、`bootstrap`、`start_*`、`stop_*`、`cancel_*`。
   - 视图渲染：`render_*`、`show_*`、`hide_*`、`play_*`，严禁在视图方法名出现 `fetch_*`、`save_*`、`submit_to_server` 等业务动词。
4. **禁用模糊与万金油命名**：禁止出现 `handle`、`process_data`、`do_work`、`run_stuff`、`manager`、`helper`、`common`、`misc`、`temp` 等空洞命名，必须落到具体领域动词与名词。
5. **跨层术语统一**：同一概念在全仓使用唯一术语，如热更分包统一使用 `pack` / `pack_id`，禁止在同一链路混用 `module_id`、`bundle_id`、`pck_name`。

## 三、扣分判定标准

- **P0 阻断**：公开门面方法名与实际副作用相反；同步/异步契约错位导致调用方漏 `await`；模块类名前缀违反 `R18`。
- **P1 整改**：空洞万金油方法名、内部辅助函数缺失 `_` 前缀、同类查询混用多套动词语汇、文件名与类名后缀不一致。
- **P2 优化**：参数名过短无语义如 `a`/`b`/`d`/`tmp`，或布尔变量缺少 `is_`/`has_`/`can_`/`should_` 前缀。
