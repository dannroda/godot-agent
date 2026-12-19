@tool
extends EditorPlugin

var panel: Control

func _enter_tree() -> void:
	panel = Label.new()
	panel.text = "Legacy main screen"
	EditorInterface.get_editor_main_screen().add_child(panel)
	_make_visible(false)

func _exit_tree() -> void:
	panel.queue_free()

func _has_main_screen() -> bool:
	return true

func _make_visible(visible: bool) -> void:
	if panel:
		panel.visible = visible

func _get_plugin_name() -> String:
	return "LegacyMS"
