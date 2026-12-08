@tool
extends EditorPlugin

## FlowGraph 底部面板与图蓝图编辑器插件门面。
##
## 定位：将可视化状态机与行为树工作台挂载至 Godot 编辑器底部停靠栏，并接管图资源双击编辑与实时调试桥接。
## 核心流程：入树注册调试器插件 -> 创建底部停靠宿主与浮动窗口宿主 -> 双击图资源自动展开底部面板或聚焦浮动窗口。
## 依赖边界：归属 addons/flow_graph 编辑器入口，仅在编辑器环境激活。

const WorkbenchScene: PackedScene = preload(FlowGraphContracts.SCENE_WORKBENCH)
const MermaidWorkbench = preload(FlowGraphContracts.SCRIPT_WORKBENCH)
const MermaidFloatingHost = preload(FlowGraphContracts.SCRIPT_FLOATING_HOST)
const MermaidEditorDebugger = preload(FlowGraphContracts.SCRIPT_EDITOR_DEBUGGER)
const MermaidResourceBridge = preload(FlowGraphContracts.SCRIPT_RESOURCE_BRIDGE)

## 游戏运行窗口内嵌模式编辑器配置键。
const SETTING_GAME_EMBED_MODE: String = FlowGraphContracts.SETTING_GAME_EMBED_MODE
## 底部面板页签标题。
const _DOCK_TITLE: String = "FlowGraph"
## 底部面板默认最小高度基准值。
const _DOCK_MIN_HEIGHT: float = 280.0

#region 私有字段

var _bottom_dock_host: Control = null
var _bottom_dock_btn: Button = null
var _workbench: MermaidWorkbench = null
var _floating_host: MermaidFloatingHost = null
var _debugger: MermaidEditorDebugger = null

#endregion


#region EditorPlugin 底部面板与资源接管生命周期

func _enter_tree() -> void:
	_debugger = MermaidEditorDebugger.new()
	add_debugger_plugin(_debugger)

	var ed_scale: float = EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	_bottom_dock_host = Control.new()
	_bottom_dock_host.name = "FlowGraphBottomDock"
	_bottom_dock_host.clip_contents = true
	_bottom_dock_host.custom_minimum_size = Vector2(0.0, roundf(_DOCK_MIN_HEIGHT * ed_scale))
	_bottom_dock_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bottom_dock_host.size_flags_vertical = Control.SIZE_EXPAND_FILL

	_workbench = WorkbenchScene.instantiate() as MermaidWorkbench
	var base_ctrl: Control = EditorInterface.get_base_control()

	_floating_host = MermaidFloatingHost.new()
	_floating_host.setup(_bottom_dock_host, base_ctrl, _workbench)

	_workbench.bind_debugger(_debugger)
	_workbench.standalone_window_toggled.connect(_apply_standalone_game_window_mode)
	_bottom_dock_btn = add_control_to_bottom_panel(_bottom_dock_host, _DOCK_TITLE)

	var ed_settings: EditorSettings = EditorInterface.get_editor_settings()
	if ed_settings != null and not ed_settings.settings_changed.is_connected(_on_editor_settings_changed):
		ed_settings.settings_changed.connect(_on_editor_settings_changed)

	_sync_standalone_window_state()


func _exit_tree() -> void:
	var ed_settings: EditorSettings = EditorInterface.get_editor_settings()
	if ed_settings != null and ed_settings.settings_changed.is_connected(_on_editor_settings_changed):
		ed_settings.settings_changed.disconnect(_on_editor_settings_changed)

	if _floating_host != null:
		_floating_host.dispose()
		_floating_host = null

	if _bottom_dock_host != null:
		remove_control_from_bottom_panel(_bottom_dock_host)
		_bottom_dock_host.queue_free()
		_bottom_dock_host = null
		_bottom_dock_btn = null
		_workbench = null
	elif _workbench != null:
		_workbench.queue_free()
		_workbench = null

	if _debugger != null:
		remove_debugger_plugin(_debugger)
		_debugger = null


func _has_main_screen() -> bool:
	return false


func _get_plugin_name() -> String:
	return _DOCK_TITLE


func _make_visible(visible: bool) -> void:
	if visible:
		_reveal_workbench()


func _handles(object: Object) -> bool:
	return MermaidResourceBridge.is_supported_resource(object)


func _edit(object: Object) -> void:
	if object == null or _workbench == null:
		return
	if MermaidResourceBridge.is_supported_resource(object):
		_workbench.open_resource(object as Resource)
		_reveal_workbench()


## 展开底部 FlowGraph 面板，若已提取为独立浮动窗口则直接聚焦该窗口。
func _reveal_workbench() -> void:
	if _floating_host != null and _floating_host.is_floating():
		_floating_host.focus_floating_window()
	elif _bottom_dock_host != null:
		make_bottom_panel_item_visible(_bottom_dock_host)

#endregion


#region 游戏运行窗口状态同步

func _sync_standalone_window_state() -> void:
	if _workbench == null:
		return
	var ed_settings: EditorSettings = EditorInterface.get_editor_settings()
	if ed_settings == null or not ed_settings.has_setting(SETTING_GAME_EMBED_MODE):
		return
	var is_standalone: bool = int(ed_settings.get_setting(SETTING_GAME_EMBED_MODE)) == -1
	_workbench.set_standalone_check_state(is_standalone)


func _apply_standalone_game_window_mode(standalone_enabled: bool) -> void:
	var ed_settings: EditorSettings = EditorInterface.get_editor_settings()
	if ed_settings == null or not ed_settings.has_setting(SETTING_GAME_EMBED_MODE):
		return
	ed_settings.set_setting(SETTING_GAME_EMBED_MODE, -1 if standalone_enabled else 1)


func _on_editor_settings_changed() -> void:
	_sync_standalone_window_state()
	if _bottom_dock_host != null and Engine.is_editor_hint():
		var ed_scale: float = EditorInterface.get_editor_scale()
		_bottom_dock_host.custom_minimum_size = Vector2(0.0, roundf(_DOCK_MIN_HEIGHT * ed_scale))

#endregion
