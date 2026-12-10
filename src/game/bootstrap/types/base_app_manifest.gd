@abstract
class_name BaseAppManifest
extends Resource

## 顶层应用模块装配清单抽象资源契约。
##
## 定位：桥接通用冷启管线 game/bootstrap 与顶层组合根 game/composition 的依赖倒置基类。
## 核心流程：由 BootConfig 强引用持有，在 ManifestBootStep 中完成宿主 UI、业务服务、路由管理与场景注入器的确定性装配。
## 依赖边界：归属 src/game/bootstrap/types，仅依赖 BootContext 与框架 Result 契约，零具体游戏业务依赖。

#region Exports
## 清单声明的默认首屏场景路径或逻辑寻址键，供 BootContext 在未设置运行期覆写时解析。
@export var entry_scene_path: String = ""
#endregion


#region Manifest Contract
## 返回清单配置的首屏场景路径或寻址键并去除首尾空白。
func resolve_entry_scene_path() -> String:
	return entry_scene_path.strip_edges()


## 按拓扑顺序异步构造并预热上层宿主与常驻业务服务，中途失败须自行完成已装配实例的逆序回滚。
@abstract
func install_async(ctx: BootContext) -> Result
#endregion
