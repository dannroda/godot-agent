@tool
extends Button
## Indicador compacto del estado de AnvilMcp en la barra inferior del editor (junto a la campana
## de notificaciones). Al hacer clic abre el menú rápido de modo Ask/Auto, setup/doctor, copia de
## config y aprobación de project tools.

signal toggle_mode_requested
signal setup_requested
signal copy_config_requested
signal approve_tools_requested

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")

const ID_TOGGLE_MODE := 1
const ID_SETUP := 2
const ID_COPY := 3
const ID_APPROVE := 4

## `() -> Dictionary`: `{listening: bool, port: int, url: String, mode: String, held_count: int}`.
var state_provider: Callable

var _menu: PopupMenu


func _init() -> void:
	name = "AnvilMcpStatus"
	flat = true
	focus_mode = Control.FOCUS_NONE
	pressed.connect(_open_menu)
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu_id)
	add_child(_menu)


## Texto del botón según el estado actual (sin copiar estado en el widget).
static func label_for(state: Dictionary) -> String:
	if not bool(state.get("listening", false)):
		return "● MCP · %s" % I18n.t("off")
	var mode_text := I18n.t("Auto") if str(state.get("mode", "ask")) == "auto" else I18n.t("Ask")
	var held := int(state.get("held_count", 0))
	if held > 0:
		return "● MCP · %s (%d)" % [mode_text, held]
	return "● MCP · %s" % mode_text


static func tooltip_for(state: Dictionary) -> String:
	if not bool(state.get("listening", false)):
		return I18n.t("AnvilMcp: server stopped. Click for diagnostics.")
	var mode_text := I18n.t("Auto") if str(state.get("mode", "ask")) == "auto" else I18n.t("Ask")
	var lines: PackedStringArray = [
		"AnvilMcp · %s" % str(state.get("url", "")),
		I18n.t("External agents mode: %s") % mode_text,
	]
	var held := int(state.get("held_count", 0))
	if held > 0:
		lines.append(I18n.t("%d project tools waiting for approval.") % held)
	return "\n".join(lines)


func refresh() -> void:
	var state := _current_state()
	text = label_for(state)
	tooltip_text = tooltip_for(state)
	var color := _status_color(state)
	add_theme_color_override(&"font_color", color)
	add_theme_color_override(&"font_hover_color", color.lightened(0.15))


## Inserta el botón junto al EditorToaster en la barra inferior; si el layout cambia, cae al toolbar.
static func attach_to_editor(plugin: EditorPlugin, button: Button) -> bool:
	var toaster: Control = EditorInterface.get_editor_toaster()
	if toaster != null and toaster.get_parent() is HBoxContainer:
		var bar := toaster.get_parent() as HBoxContainer
		bar.add_child(button)
		bar.move_child(button, toaster.get_index())
		return true
	plugin.add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, button)
	return false


static func detach_from_editor(plugin: EditorPlugin, button: Button, in_bottom_bar: bool) -> void:
	if not is_instance_valid(button):
		return
	if not in_bottom_bar:
		plugin.remove_control_from_container(EditorPlugin.CONTAINER_TOOLBAR, button)
	button.queue_free()


func _current_state() -> Dictionary:
	return state_provider.call() if state_provider.is_valid() else {}


func _status_color(state: Dictionary) -> Color:
	var base := EditorInterface.get_base_control() if Engine.is_editor_hint() else null
	if not bool(state.get("listening", false)):
		return base.get_theme_color(&"error_color", &"Editor") if base else Color(0.95, 0.4, 0.4)
	if int(state.get("held_count", 0)) > 0:
		return base.get_theme_color(&"warning_color", &"Editor") if base else Color(0.95, 0.78, 0.35)
	return base.get_theme_color(&"success_color", &"Editor") if base else Color(0.45, 0.85, 0.55)


func _open_menu() -> void:
	var state := _current_state()
	var is_auto := str(state.get("mode", "ask")) == "auto"
	var held := int(state.get("held_count", 0))
	_menu.clear()
	_menu.add_item(
		I18n.t("Switch external agents to Ask") if is_auto else I18n.t("Switch external agents to Auto"),
		ID_TOGGLE_MODE)
	_menu.add_separator()
	_menu.add_item(I18n.t("Setup agents & Doctor…"), ID_SETUP)
	_menu.add_item(I18n.t("Copy MCP config"), ID_COPY)
	var approve_label := I18n.t("Approve project tools (%d)…") % held if held > 0 else I18n.t("Approve project tools…")
	_menu.add_item(approve_label, ID_APPROVE)
	_menu.set_item_disabled(_menu.get_item_index(ID_APPROVE), held <= 0)
	_menu.reset_size()
	var screen_pos := get_screen_position()
	_menu.position = Vector2i(int(screen_pos.x), int(screen_pos.y) - _menu.size.y)
	_menu.popup()


func _on_menu_id(id: int) -> void:
	match id:
		ID_TOGGLE_MODE:
			toggle_mode_requested.emit()
		ID_SETUP:
			setup_requested.emit()
		ID_COPY:
			copy_config_requested.emit()
		ID_APPROVE:
			approve_tools_requested.emit()
