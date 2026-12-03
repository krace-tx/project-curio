@tool
extends EditorPlugin

## 编辑器插件生命周期入口，负责自动挂载与卸载全局 PerfStat 单例

const AUTOLOAD_NAME: String = "PerfStat"
const AUTOLOAD_PATH: String = "res://addons/perf_stat/perf_stat.gd"


## 启用插件时向工程自动注册 PerfStat 单例
func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)


## 停用插件时从工程移除 PerfStat 单例
func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD_NAME)
