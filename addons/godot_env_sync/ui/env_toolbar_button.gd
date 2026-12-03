@tool
class_name EnvToolbarButton
extends Button

## 编辑器顶部工具栏环境同步状态徽章按钮


func _init() -> void:
	var s: float = EnvEditorTheme.editor_scale()
	flat = true
	text = "Env Sync"
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2(EnvEditorTheme.scaled(88.0, s), EnvEditorTheme.scaled(28.0, s))


func update_from_report(report: EnvSyncReport) -> void:
	if report != null and report.is_synced():
		text = "Env Sync"
		icon = EnvEditorTheme.icon(&"StatusSuccess")
		modulate = Color(0.88, 0.98, 0.90)
	else:
		text = "Env Drift"
		icon = EnvEditorTheme.icon(&"StatusWarning")
		modulate = Color(1.0, 0.88, 0.52)
