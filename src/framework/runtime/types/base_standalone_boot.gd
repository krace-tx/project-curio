@abstract
class_name BaseStandaloneBoot
extends RefCounted

## 编辑器单场景独立运行冷启提供器抽象契约。
##
## 定位：归属 framework/runtime/types，为 App 单场景保底启动与上层冷启编排管线提供依赖倒置桥接。
## 核心流程：由 App 在检测到非主入口直跑时按 ProjectSettings 配置路径动态实例化并调用 run_standalone_async。
## 依赖边界：仅依赖框架 Result 契约，零上层业务或宿主路径耦合。


#region Standalone Boot Contract
## 执行包含内核、环境预设与上层常驻模块清单的单飞幂等冷启装配，不触发首屏场景重定向。
@abstract
func run_standalone_async() -> Result
#endregion
