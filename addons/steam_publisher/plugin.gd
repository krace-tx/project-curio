@tool
extends EditorPlugin

## Steamworks 原生跨端导出与 SteamPipe 发布台编辑器插件门面

const DIALOG_SCENE_PATH: String = "res://addons/steam_publisher/ui/steam_publisher_dialog.tscn"

var _service: SteamPublisherService = null
var _toolbar_btn: SteamToolbarButton = null
var _dialog: SteamPublisherDialog = null
var _editor_export_node: Node = null
var _registered_menu_title: String = ""
var _last_locale: StringName = &""


func _enter_tree() -> void:
	_service = SteamPublisherService.new()
	SteamConfigSyncer.sync_project_files(_service.project_root(), _service.config())
	_last_locale = SteamEditorI18n.detect_editor_locale()

	_toolbar_btn = SteamToolbarButton.new()
	_toolbar_btn.update_state(_service.config())
	_toolbar_btn.pressed.connect(open_publisher_dialog)
	add_control_to_container(CONTAINER_TOOLBAR, _toolbar_btn)
	_register_localized_menu()

	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if not es.settings_changed.is_connected(_on_editor_settings_changed):
			es.settings_changed.connect(_on_editor_settings_changed)
	_bind_editor_export_signal()


func _exit_tree() -> void:
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if es.settings_changed.is_connected(_on_editor_settings_changed):
			es.settings_changed.disconnect(_on_editor_settings_changed)
	_unbind_editor_export_signal()

	if not _registered_menu_title.is_empty():
		remove_tool_menu_item(_registered_menu_title)
		_registered_menu_title = ""
	if _toolbar_btn != null:
		remove_control_from_container(CONTAINER_TOOLBAR, _toolbar_btn)
		_toolbar_btn.queue_free()
		_toolbar_btn = null
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.free()
		_dialog = null
	if _service != null:
		_service.shutdown()
		_service = null


func open_publisher_dialog() -> void:
	if _dialog == null or not is_instance_valid(_dialog):
		if not _instantiate_dialog():
			return
	_dialog.apply_locale()
	_dialog.apply_editor_theme()
	_dialog.refresh_status()
	var s: float = SteamEditorTheme.editor_scale()
	var target_size := Vector2i(SteamEditorTheme.scaled(1040.0, s), SteamEditorTheme.scaled(760.0, s))
	if _dialog.visible:
		_dialog.grab_focus()
	else:
		_dialog.popup_centered(target_size)
	_dialog.sync_chrome_post_popup()


func open_native_export_dialog() -> void:
	if not Engine.is_editor_hint() or get_tree() == null:
		return
	var es: EditorSettings = EditorInterface.get_editor_settings()
	var export_sc: Shortcut = es.get_shortcut("editor/export") if es != null and es.has_method("get_shortcut") else null
	if export_sc != null:
		for node: Node in get_tree().root.find_children("*", "PopupMenu", true, false):
			var pm := node as PopupMenu
			if pm == null:
				continue
			for i: int in range(pm.item_count):
				if pm.get_item_shortcut(i) == export_sc:
					pm.id_pressed.emit(pm.get_item_id(i))
					return
	for win_node: Node in get_tree().root.find_children("*", "ProjectExportDialog", true, false):
		var export_win := win_node as Window
		if export_win != null:
			var s: float = SteamEditorTheme.editor_scale()
			export_win.popup_centered_clamped(Vector2i(SteamEditorTheme.scaled(900.0, s), SteamEditorTheme.scaled(500.0, s)), 0.7)
			return


func _instantiate_dialog() -> bool:
	var packed := ResourceLoader.load(
		DIALOG_SCENE_PATH,
		"PackedScene",
		ResourceLoader.CACHE_MODE_REPLACE_DEEP
	) as PackedScene
	if packed == null:
		return false
	_dialog = packed.instantiate() as SteamPublisherDialog
	if _dialog == null:
		return false
	_dialog.setup(_service)
	_dialog.config_updated.connect(_on_config_updated)
	_dialog.open_export_dialog_requested.connect(open_native_export_dialog)
	if Engine.is_editor_hint() and EditorInterface.get_base_control() != null:
		EditorInterface.get_base_control().add_child(_dialog)
	return true


func _bind_editor_export_signal() -> void:
	if not Engine.is_editor_hint() or get_tree() == null:
		return
	var found: Array[Node] = get_tree().root.find_children("*", "EditorExport", true, false)
	if found.is_empty():
		return
	_editor_export_node = found[0]
	if _editor_export_node.has_signal("export_presets_updated") and not _editor_export_node.is_connected("export_presets_updated", _on_export_presets_updated):
		_editor_export_node.connect("export_presets_updated", _on_export_presets_updated)


func _unbind_editor_export_signal() -> void:
	if _editor_export_node != null and is_instance_valid(_editor_export_node):
		if _editor_export_node.is_connected("export_presets_updated", _on_export_presets_updated):
			_editor_export_node.disconnect("export_presets_updated", _on_export_presets_updated)
	_editor_export_node = null


func _on_export_presets_updated() -> void:
	if _dialog != null and is_instance_valid(_dialog) and _dialog.visible:
		_dialog.refresh_status()


func _register_localized_menu() -> void:
	var next_title: String = SteamEditorI18n.t(&"menu.title")
	if _registered_menu_title == next_title:
		return
	if not _registered_menu_title.is_empty():
		remove_tool_menu_item(_registered_menu_title)
	_registered_menu_title = next_title
	add_tool_menu_item(_registered_menu_title, open_publisher_dialog)


func _on_editor_settings_changed() -> void:
	var cur_loc: StringName = SteamEditorI18n.detect_editor_locale()
	if cur_loc != _last_locale:
		_last_locale = cur_loc
		_register_localized_menu()
	if _toolbar_btn != null and _service != null:
		_toolbar_btn.update_state(_service.config())
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.apply_locale()
		_dialog.apply_editor_theme()
		_dialog.refresh_status()


func _on_config_updated(config: SteamPublishConfig) -> void:
	if _toolbar_btn != null:
		_toolbar_btn.update_state(config)
