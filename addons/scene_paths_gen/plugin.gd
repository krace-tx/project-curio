@tool
extends EditorPlugin

## 入口场景路径与分包映射生成器插件。
## 监听编辑器文件系统变动并提供顶部工具栏快捷同步命令。
## 在文件系统频繁保存时执行定时防抖，避免高频并发重写。

## 编辑器菜单项显示文本。
const _TOOL_MENU_LABEL: String = "Sync ScenePaths"
## 文件系统变动触发扫描的防抖时间阈值，单位为秒。
const _DEBOUNCE_SEC: float = 0.35

## 用于延迟执行文件系统变动扫描的单次定时器实例。
var _debounce_timer: Timer = null


## 插件启用时初始化防抖定时器、注册文件系统事件监听与顶部菜单项。
func _enter_tree() -> void:
	_debounce_timer = Timer.new()
	_debounce_timer.one_shot = true
	_debounce_timer.wait_time = _DEBOUNCE_SEC
	_debounce_timer.timeout.connect(_on_debounce_timeout)
	add_child(_debounce_timer)

	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if fs != null and not fs.filesystem_changed.is_connected(_on_filesystem_changed):
		fs.filesystem_changed.connect(_on_filesystem_changed)
	add_tool_menu_item(_TOOL_MENU_LABEL, _on_manual_sync)
	ScenePathsGenerator.generate_if_changed()


## 插件禁用时清理菜单项、注销文件系统监听并释放防抖定时器。
func _exit_tree() -> void:
	remove_tool_menu_item(_TOOL_MENU_LABEL)
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if fs != null and fs.filesystem_changed.is_connected(_on_filesystem_changed):
		fs.filesystem_changed.disconnect(_on_filesystem_changed)
	if _debounce_timer != null:
		_debounce_timer.queue_free()
		_debounce_timer = null


## 响应编辑器文件系统变化并重置防抖倒计时。
func _on_filesystem_changed() -> void:
	if _debounce_timer != null:
		_debounce_timer.start()


## 防抖定时器超时触发，检测文件内容并按需刷新编辑器文件系统。
func _on_debounce_timeout() -> void:
	if ScenePathsGenerator.generate_if_changed():
		var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
		if fs != null:
			fs.scan()


## 响应顶部菜单手动触发场景路径映射生成。
func _on_manual_sync() -> void:
	ScenePathsGenerator.generate_if_changed()
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if fs != null:
		fs.scan()
