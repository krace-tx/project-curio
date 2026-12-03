class_name ShaderScopeSnapshot
extends BaseParams

## 着色器作用域运行期只读诊断快照，由 [code]App.shader.get_scope_snapshots[/code] 产出。[br]
## 继承自 [BaseParams]，支持直接序列化导出用于性能面板展示与租约泄漏排查。


#region 作用域状态字段

## 作用域唯一标识，对应启动常驻、模块级或场景级命名空间。
var scope_id: StringName = &""

## 当前持有的活跃租约引用计数，归零时触发独占资源解钉释放。
var lease_count: int = 0

## 作用域当前是否处于激活态，与 [code]lease_count > 0[/code] 保持一致。
var is_active: bool = false

## 关联预热配置清单中声明的原始资源路径总数。
var path_count: int = 0

## 当前由该作用域向资产缓存实际钉住的去重资源数量。
var pinned_count: int = 0

## 作用域激活期间是否开启资产缓存钉住策略。
var pin_in_asset_cache: bool = true

## 该作用域分帧执行 GPU 烘烤的单帧耗时预算上限，单位毫秒。
var frame_budget_ms: float = ShaderWarmupConfig.DEFAULT_FRAME_BUDGET_MS

#endregion
