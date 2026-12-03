@tool
class_name SteamToolbarButton
extends Button

## 编辑器右上角工具栏入口按钮，采用编辑器原生文字色与状态图标


func _init() -> void:
	var s: float = SteamEditorTheme.editor_scale()
	flat = true
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(SteamEditorTheme.scaled(88.0, s), SteamEditorTheme.scaled(28.0, s))
	text = SteamEditorI18n.t(&"toolbar.ready")
	icon = SteamEditorTheme.icon(&"StatusSuccess")


func update_state(config: SteamPublishConfig) -> void:
	var is_locked: bool = (
		config == null
		or config.offline_mode
		or config.active_edition == SteamEditionProfile.Edition.SPACEWAR
		or config.active_profile().app_id <= 0
	)
	if is_locked:
		text = SteamEditorI18n.t(&"toolbar.locked")
		icon = SteamEditorTheme.icon(&"StatusWarning")
	else:
		text = SteamEditorI18n.t(&"toolbar.ready")
		icon = SteamEditorTheme.icon(&"StatusSuccess")
