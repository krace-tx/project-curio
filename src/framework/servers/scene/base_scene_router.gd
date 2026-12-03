@abstract
class_name BaseSceneRouter
extends Node

## 顶层场景路由与 6 阶段转场编排门面契约（Scene Router Facade Contract）。[br]
##
## 本抽象基类作为业务层触发场景加载、压栈、出栈、预载与转场流水线的唯一规范入口，核心职责：[br]
## - 场景历史栈与收环管理：支持深度回退栈与栈底幂等收环；[br]
## - 6 阶段单主干流转管线：支持隐身先载后卸（[constant SceneLoadOrder.STAGED_LOAD_FIRST]）与净底图先卸后载削峰（[constant SceneLoadOrder.UNLOAD_FIRST_SNAPSHOT]）；[br]
## - 栈级引用计数资产租约与错峰内存修剪：联动 [BaseAssetSystem] 自动钉住活跃栈资产并在帧率稳定后修剪冷缓存；[br]
## - 按需瞬态加载遮罩托管：支持重型舞台按需挂载 [BaseSceneLoadingOverlay] 并在揭幕后自动销毁。[br]
##
## 业务代码应统一通过 [code]App.scene[/code] 访问本契约提供的方法。


#region Public Queries
## 获取当前栈顶处于激活展示态的场景实例；若当前无激活场景则返回 [code]null[/code]。
@abstract
func current() -> BaseScene


## 获取当前栈顶场景对应的资源路径；若当前无激活场景则返回空字符串。
@abstract
func current_path() -> String


## 获取当前场景历史栈的深度（层数）。
@abstract
func depth() -> int


## 查询当前场景栈是否为空（尚未挂载任何有效场景）。
@abstract
func is_empty() -> bool


## 查询当前是否正处于场景切换/转场流水线执行期间。
@abstract
func is_transitioning() -> bool
#endregion


#region Public Scene Navigation & Preload APIs
## 替换当前场景（Replace 语义）。[br]
##
## 清空当前栈顶场景并将新场景置于栈顶。支持通过 [param options] 配置加载先后序、内存策略与瞬态加载遮罩。[br]
## [b]注意：[/b]本方法为异步方法，调用端必须使用 [code]await[/code] 等待结果。[br]
##
## [param path] 新场景的 [code].tscn[/code] 资源绝对路径（[code]res://[/code] 开头）。[br]
## [param params] 跨场景传递的强类型参数契约实例（继承自 [BaseParams]）。[br]
## [param transition] 转场动画类型（见 [SceneTransitionType]，默认 [constant SceneTransitionType.AUTO]）。[br]
## [param options] 高级导航调度选项（见 [SceneNavOptions]，为 [code]null[/code] 时采用标准默认策略）。
@abstract
func replace(
	path: String,
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result


## 压入新场景（Push 语义）。[br]
##
## 当前场景保留在栈底热休眠（冻结帧步进并保持资产 Pin 租约），新场景压入栈顶。[br]
## [b]注意：[/b]本方法为异步方法，调用端必须使用 [code]await[/code] 等待结果。
@abstract
func push(
	path: String,
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result


## 弹出当前栈顶场景（Pop 语义）。[br]
##
## 当前栈顶触发退出并解绑资产租约，下层被压住的旧场景恢复显示并触发 [method BaseScene._on_resume]。[br]
## [b]注意：[/b]本方法为异步方法，调用端必须使用 [code]await[/code] 等待结果。
@abstract
func pop(
	params: BaseParams = null,
	transition: int = SceneTransitionType.AUTO,
	options: SceneNavOptions = null
) -> Result


## 将已预先实例化的场景对象作为当前根节点绑定入栈（主要供启动器或编辑器独立运行首屏接管使用）。
@abstract
func bind(path: String, scene: BaseScene, params: BaseParams = null) -> Result


## 在后台静默预加载目标场景及其附加依赖资源至缓存池（不实例化节点树，适合在 [method BaseScene._on_settled] 空闲窗口调用）。
@abstract
func preload_scene(
	path: String,
	extra_assets: Array[String] = [],
	on_progress: Callable = Callable()
) -> Result
#endregion
