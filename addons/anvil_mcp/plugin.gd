@tool
extends EditorPlugin
## Punto de entrada de AnvilMcp (plugin.cfg). Como el del agente, no nombra scripts: anvil.gd se carga
## con load() para que habilitar el plugin no recompile todo lo que nombra (m16-15).

const ANVIL_PATH := "res://addons/anvil_mcp/mcp/anvil.gd"
const EXPORT_PLUGIN_PATH := "res://addons/anvil_mcp/export/anvil_export_plugin.gd"
## Ajustes del editor (de esta máquina). El puerto viejo del agente se toma la primera vez.
const KEY_PORT := "anvil_mcp/port"
const OLD_KEY_PORT := "godot_agent/mcp/port"
## Aprobaciones de esta máquina (comandos y tools del proyecto): las mismas que usa el agente.
const KEY_APPROVED := "godot_agent/security/approved_commands"
## El idioma elegido en el agente, si está; si no, el del editor (I18n es de la librería común).
const KEY_LANGUAGE := "godot_agent/ui/language"
const I18N_PATH := "res://addons/forge_anvil_common/core/i18n.gd"
## Ajustes del proyecto (Project Settings, «Avanzado»): [clave, valor por defecto, hint, hint_string].
const PROJECT_SETTINGS: Array = [
	["anvil_mcp/tools/max_output_chars", 20000, PROPERTY_HINT_RANGE, "1000,200000,1000"],
	["anvil_mcp/tools/max_image_side", 1280, PROPERTY_HINT_RANGE, "256,4096,16"],
	["anvil_mcp/tools/compact_list", true, PROPERTY_HINT_NONE, ""],
	["anvil_mcp/tools/project_tools_dir", "res://agent_tools", PROPERTY_HINT_DIR, ""],
	["anvil_mcp/playtest/on_manual_runs", false, PROPERTY_HINT_NONE, ""],
]

## anvil.gd. Sin tipo a propósito (ver arriba).
var anvil: Node
var _export_plugin: EditorExportPlugin


func _enter_tree() -> void:
	var settings := EditorInterface.get_editor_settings()
	if not settings.has_setting(KEY_PORT):
		settings.set_setting(KEY_PORT, int(settings.get_setting(OLD_KEY_PORT)) if settings.has_setting(OLD_KEY_PORT) else 0)
	settings.set_initial_value(KEY_PORT, 0, false)
	settings.add_property_info({"name": KEY_PORT, "type": TYPE_INT, "hint": PROPERTY_HINT_RANGE, "hint_string": "0,65535,1"})
	for row: Array in PROJECT_SETTINGS:
		if not ProjectSettings.has_setting(row[0]):
			ProjectSettings.set_setting(row[0], row[1])
		ProjectSettings.set_initial_value(row[0], row[1])
		ProjectSettings.set_as_basic(row[0], false)
		ProjectSettings.add_property_info({"name": row[0], "type": typeof(row[1]), "hint": row[2], "hint_string": row[3]})
	var editor_language := ""
	for key: String in ["interface/editor/localization/editor_language", "interface/editor/editor_language"]:
		if settings.has_setting(key):
			editor_language = str(settings.get_setting(key))
			break
	load(I18N_PATH).setup(str(settings.get_setting(KEY_LANGUAGE)) if settings.has_setting(KEY_LANGUAGE) else "", editor_language)
	anvil = load(ANVIL_PATH).new(self)
	anvil.port = clampi(int(settings.get_setting(KEY_PORT)), 0, 65535)
	anvil.max_output_chars = int(ProjectSettings.get_setting("anvil_mcp/tools/max_output_chars"))
	anvil.max_image_side = int(ProjectSettings.get_setting("anvil_mcp/tools/max_image_side"))
	anvil.compact = bool(ProjectSettings.get_setting("anvil_mcp/tools/compact_list"))
	anvil.project_tools_dir = str(ProjectSettings.get_setting("anvil_mcp/tools/project_tools_dir"))
	anvil.is_approved = func(key: String) -> bool:
		var approved: Variant = EditorInterface.get_editor_settings().get_setting(KEY_APPROVED) if EditorInterface.get_editor_settings().has_setting(KEY_APPROVED) else {}
		return approved is Dictionary and (approved as Dictionary).has(key)
	anvil.playtest_on_manual_runs = func() -> bool: return bool(ProjectSettings.get_setting("anvil_mcp/playtest/on_manual_runs", false))
	add_child(anvil)
	anvil.start()
	add_tool_menu_item(_menu_label(), _copy_config)
	_export_plugin = load(EXPORT_PLUGIN_PATH).new()
	_export_plugin.remove_playtest_autoload = anvil.remove_playtest_autoload
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	remove_tool_menu_item(_menu_label())
	if _export_plugin:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
	if is_instance_valid(anvil):
		anvil.stop()
		anvil.queue_free()
	anvil = null


static func _menu_label() -> String:
	var I18n: Script = load(I18N_PATH)
	return I18n.t("AnvilMcp: copy the MCP config")


## Proyecto → Herramientas: la entrada `mcpServers` para otro agente, al portapapeles.
func _copy_config() -> void:
	var I18n: Script = load(I18N_PATH)
	var config: String = anvil.external_config() if is_instance_valid(anvil) else ""
	if config.is_empty():
		EditorInterface.get_editor_toaster().push_toast(I18n.t("The AnvilMcp MCP server isn't listening: look at the Output for why."), EditorToaster.SEVERITY_WARNING)
		return
	DisplayServer.clipboard_set(config)
	EditorInterface.get_editor_toaster().push_toast(I18n.t("Copied: paste it into your agent's MCP configuration (for example .mcp.json). Calls that change the project ask here first."))


## Justo antes de correr el juego: el autoload de playtest si lo pidió una tool.
func _build() -> bool:
	return anvil.build() if is_instance_valid(anvil) else true


func _get_plugin_name() -> String:
	return "AnvilMcp"
