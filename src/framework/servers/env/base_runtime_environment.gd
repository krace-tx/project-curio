@abstract
class_name BaseRuntimeEnvironment
extends RefCounted

## 运行环境不可变只读事实快照门面契约。[br]
##
## 定位：对外暴露 App.env 的唯一只读接口，涵盖部署档位、构建形态、物理平台与启动参数查询。[br]
## 依赖边界：纯只读契约，不承载业务配置注册与可变策略调度。


#region Deployment Tier
## 获取当前部署环境档位枚举值。
@abstract
func get_tier() -> EnvType.Tier


## 获取当前部署环境档位标准大写名称。
@abstract
func get_tier_name() -> String


## 当前是否为本机开发环境。
@abstract
func is_local() -> bool


## 当前是否为正式生产环境。
@abstract
func is_prod() -> bool
#endregion


#region Host, Build & Version
## 当前是否运行于 Godot 编辑器进程内。
@abstract
func is_editor() -> bool


## 当前是否为 Debug 构建版本。
@abstract
func is_debug_build() -> bool


## 当前是否为非编辑器的 Release 正式发布构建。
@abstract
func is_release_build() -> bool


## 查询当前包体是否携带指定的导出 Feature Tag。
@abstract
func has_feature(tag: String) -> bool


## 获取工程配置的应用版本号字符串。
@abstract
func get_app_version() -> String
#endregion


#region Platform
## 获取当前操作系统平台名称。
@abstract
func get_platform_name() -> String


## 当前是否运行于桌面操作系统。
@abstract
func is_desktop() -> bool


## 当前是否运行于移动端真机环境。
@abstract
func is_mobile() -> bool


## 当前是否运行于 Web 浏览器平台。
@abstract
func is_web() -> bool
#endregion


#region Launch Arguments & Diagnostics
## 按键名读取启动命令行参数值，未提供时返回默认值。
@abstract
func get_arg(key: String, default_value: String = "") -> String


## 查询启动命令行是否包含指定布尔开关标志。
@abstract
func has_flag(flag: String) -> bool


## 导出当前运行环境全部只读事实的诊断快照字典。
@abstract
func get_diagnostics() -> Dictionary
#endregion
