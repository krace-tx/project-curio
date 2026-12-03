@tool
extends EditorPlugin

## 引擎跨版本构建环境同步插件门面

signal environment_synced(contract: Dictionary)

const MENU_TITLE: String = "Env Sync"
const DIALOG_SCENE_PATH: String = "res://addons/godot_env_sync/ui/env_sync_dialog.tscn"

var _service: EnvSyncService = null
var _toolbar_btn: EnvToolbarButton = null
var _dialog: EnvSyncDialog = null


func _enter_tree() -> void:
	_service = EnvSyncService.new()
	_toolbar_btn = EnvToolbarButton.new()
	_toolbar_btn.pressed.connect(open_sync_dialog)
	add_control_to_container(CONTAINER_TOOLBAR, _toolbar_btn)
	add_tool_menu_item(MENU_TITLE, open_sync_dialog)

	var dlg_scene := ResourceLoader.load(DIALOG_SCENE_PATH) as PackedScene
	if dlg_scene != null:
		_dialog = dlg_scene.instantiate() as EnvSyncDialog
		if _dialog != null:
			_dialog.setup(_service)
			_dialog.status_refreshed.connect(_on_status_refreshed)
			EditorInterface.get_base_control().add_child(_dialog)

	call_deferred("_run_startup_check")


func _exit_tree() -> void:
	remove_tool_menu_item(MENU_TITLE)
	if _toolbar_btn != null:
		remove_control_from_container(CONTAINER_TOOLBAR, _toolbar_btn)
		_toolbar_btn.queue_free()
		_toolbar_btn = null
	if _dialog != null:
		_dialog.free()
		_dialog = null
	if _service != null:
		_service.shutdown()
		_service = null


func open_sync_dialog() -> void:
	if _dialog == null:
		return
	_dialog.refresh_all(false)
	_popup_dialog_scaled()


func _run_startup_check() -> void:
	if _dialog == null:
		return
	var report: EnvSyncReport = _dialog.refresh_all(false)
	if report != null and report.drift != null and report.drift.version_changed:
		_popup_dialog_scaled()


func _popup_dialog_scaled() -> void:
	var s: float = EnvEditorTheme.editor_scale()
	_dialog.popup_centered(Vector2i(EnvEditorTheme.scaled(1080.0, s), EnvEditorTheme.scaled(740.0, s)))


func _on_status_refreshed(report: EnvSyncReport) -> void:
	if _toolbar_btn != null:
		_toolbar_btn.update_from_report(report)
	if report != null and report.is_synced() and report.contract != null:
		environment_synced.emit(report.contract.to_dict())
