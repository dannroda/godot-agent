@tool
extends EditorPlugin
## Punto de entrada de AnvilMcp (plugin.cfg). Como el del agente, no nombra scripts: anvil.gd se carga
## con load() para que habilitar el plugin no recompile todo lo que nombra (m16-15).

const ANVIL_PATH := "res://addons/anvil_mcp/mcp/anvil.gd"
const EXPORT_PLUGIN_PATH := "res://addons/anvil_mcp/editor/anvil_export_plugin.gd"
const STATUS_BUTTON_PATH := "res://addons/anvil_mcp/editor/anvil_status_button.gd"
const SETUP_DIALOG_PATH := "res://addons/anvil_mcp/editor/anvil_setup_dialog.gd"
const SETUP_PATH := "res://addons/anvil_mcp/editor/anvil_setup.gd"
## Ajustes del editor (de esta máquina). El puerto viejo del agente se toma la primera vez.
const KEY_PORT := "anvil_mcp/port"
const OLD_KEY_PORT := "godot_agent/mcp/port"
## Modo de permiso para agentes externos en esta máquina ("ask" o "auto"). Nunca va en project.godot.
const KEY_EXTERNAL_MODE := "anvil_mcp/external_mode"
## Aprobaciones de esta máquina (comandos y tools del proyecto): las mismas que usa el agente.
const KEY_APPROVED := "godot_agent/security/approved_commands"
## El idioma elegido en el agente, si está; si no, el del editor (I18n es de la librería común).
const KEY_LANGUAGE := "godot_agent/ui/language"
const I18N_PATH := "res://addons/anvil_mcp/common/core/i18n.gd"
## Hasta 0.6.x la librería común estaba en addons/forge_anvil_common/. El zip del agente trae ahí solo
## version.cfg (para el updater de 0.6.x) y acá se borra la carpeta, salvo que la maneje godot-manager:
## su plugins.lock la lista y la saca él en la próxima actualización.
const OLD_COMMON := "addons/forge_anvil_common"
const UPDATER_PATH := "res://addons/anvil_mcp/common/core/addon_updater.gd"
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
var _status_button: Button
var _status_in_bottom_bar: bool = false


func _enter_tree() -> void:
	var settings := EditorInterface.get_editor_settings()
	if not settings.has_setting(KEY_PORT):
		settings.set_setting(KEY_PORT, int(settings.get_setting(OLD_KEY_PORT)) if settings.has_setting(OLD_KEY_PORT) else 0)
	settings.set_initial_value(KEY_PORT, 0, false)
	settings.add_property_info({"name": KEY_PORT, "type": TYPE_INT, "hint": PROPERTY_HINT_RANGE, "hint_string": "0,65535,1"})
	if not settings.has_setting(KEY_EXTERNAL_MODE):
		settings.set_setting(KEY_EXTERNAL_MODE, "ask")
	settings.set_initial_value(KEY_EXTERNAL_MODE, "ask", false)
	settings.add_property_info({"name": KEY_EXTERNAL_MODE, "type": TYPE_STRING, "hint": PROPERTY_HINT_ENUM, "hint_string": "ask,auto"})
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
	if remove_old_common():
		EditorInterface.get_resource_filesystem().scan.call_deferred()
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
	anvil.external_mode_provider = _external_mode
	anvil.external_mode_setter = _set_external_mode
	add_child(anvil)
	anvil.start()
	add_tool_menu_item(_menu_label(), _copy_config)
	add_tool_menu_item(_setup_menu_label(), _open_setup_dialog)
	add_tool_menu_item(_approve_menu_label(), _review_held_tools)
	add_tool_menu_item(_mode_menu_label(), _toggle_external_mode)
	_setup_status_button()
	if not settings.settings_changed.is_connected(_refresh_status):
		settings.settings_changed.connect(_refresh_status)
	anvil.project_tools_changed.connect(_refresh_status)
	_announce_held_tools.call_deferred()
	_repair_agent_configs.call_deferred()
	_export_plugin = load(EXPORT_PLUGIN_PATH).new()
	_export_plugin.remove_playtest_autoload = anvil.remove_playtest_autoload
	add_export_plugin(_export_plugin)


func _exit_tree() -> void:
	var settings := EditorInterface.get_editor_settings()
	if settings and settings.settings_changed.is_connected(_refresh_status):
		settings.settings_changed.disconnect(_refresh_status)
	if is_instance_valid(_status_button):
		load(STATUS_BUTTON_PATH).detach_from_editor(self, _status_button, _status_in_bottom_bar)
	_status_button = null
	remove_tool_menu_item(_menu_label())
	remove_tool_menu_item(_setup_menu_label())
	remove_tool_menu_item(_approve_menu_label())
	remove_tool_menu_item(_mode_menu_label())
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


static func _approve_menu_label() -> String:
	var I18n: Script = load(I18N_PATH)
	return I18n.t("AnvilMcp: approve the project's tools…")


static func _setup_menu_label() -> String:
	var I18n: Script = load(I18N_PATH)
	return I18n.t("AnvilMcp: setup agents & doctor…")


static func _mode_menu_label() -> String:
	var I18n: Script = load(I18N_PATH)
	return I18n.t("AnvilMcp: toggle external agents Auto mode")


func _external_mode() -> String:
	var settings := EditorInterface.get_editor_settings()
	var value := str(settings.get_setting(KEY_EXTERNAL_MODE)) if settings.has_setting(KEY_EXTERNAL_MODE) else "ask"
	return value if value in ["ask", "auto"] else "ask"


func _set_external_mode(mode: String) -> void:
	var clean := mode if mode in ["ask", "auto"] else "ask"
	EditorInterface.get_editor_settings().set_setting(KEY_EXTERNAL_MODE, clean)
	_refresh_status()


func _setup_status_button() -> void:
	var script: Script = load(STATUS_BUTTON_PATH)
	_status_button = script.new()
	_status_button.set(&"state_provider", _status_state)
	_status_button.connect(&"toggle_mode_requested", _toggle_external_mode)
	_status_button.connect(&"setup_requested", _open_setup_dialog)
	_status_button.connect(&"copy_config_requested", _copy_config)
	_status_button.connect(&"approve_tools_requested", _review_held_tools)
	_status_in_bottom_bar = bool(script.call(&"attach_to_editor", self, _status_button))
	_refresh_status()


func _status_state() -> Dictionary:
	var listening: bool = is_instance_valid(anvil) and bool(anvil.call(&"is_listening"))
	var held: Array = anvil.call(&"held_project_tools") if is_instance_valid(anvil) else []
	var anvil_script: Script = load(ANVIL_PATH)
	var editors_dir: String = str(anvil_script.call(&"editors_dir")) if anvil_script else ""
	return {
		"listening": listening,
		"port": int(anvil.call(&"listening_port")) if listening else 0,
		"url": str(anvil.call(&"url")) if listening else "",
		"mode": _external_mode(),
		"held_count": held.size(),
		"editor_record": editors_dir.path_join("%d.json" % OS.get_process_id()) if not editors_dir.is_empty() else "",
		"connection_path": ProjectSettings.globalize_path("res://.godot/anvil_mcp/connection.json"),
	}


## Las configs de agentes que apuntaban a un Godot que ya no está pasan a este (anvil_setup.gd).
func _repair_agent_configs() -> void:
	if not is_instance_valid(anvil):
		return
	var I18n: Script = load(I18N_PATH)
	for path: String in load(SETUP_PATH).repair_agents(anvil.call(&"stdio_entry"), ProjectSettings.globalize_path("res://")):
		print(I18n.t("AnvilMcp: the `godot` entry in %s pointed to a Godot that no longer exists; it now uses %s. Restart the agent to reconnect.") % [path, OS.get_executable_path()])


func _open_setup_dialog() -> void:
	var dialog: AcceptDialog = load(SETUP_DIALOG_PATH).new()
	dialog.set(&"state_provider", _status_state)
	dialog.set(&"entry_provider", func() -> Dictionary:
		return anvil.call(&"stdio_entry") if is_instance_valid(anvil) else {})
	dialog.call(&"refresh")
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible:
			dialog.queue_free())
	EditorInterface.popup_dialog_centered(dialog, Vector2i(620, 480))


func _refresh_status() -> void:
	if is_instance_valid(_status_button):
		_status_button.call(&"refresh")


func _toggle_external_mode() -> void:
	var I18n: Script = load(I18N_PATH)
	var next := "auto" if _external_mode() != "auto" else "ask"
	_set_external_mode(next)
	if next == "auto":
		EditorInterface.get_editor_toaster().push_toast(I18n.t("AnvilMcp: external agents set to Auto (edits, run and approved project tools run without asking; restart still asks)."))
	else:
		EditorInterface.get_editor_toaster().push_toast(I18n.t("AnvilMcp: external agents set to Ask (changes ask in the editor first)."))


## Al arrancar, si hay tools del proyecto sin aprobar en esta máquina, dónde aprobarlas. Con ForgeAgent
## activo no: él las avisa en el chat, con su propio botón.
func _announce_held_tools() -> void:
	if not is_instance_valid(anvil) or EditorInterface.is_plugin_enabled("forge_agent"):
		return
	var held: Array = anvil.held_project_tools()
	if held.is_empty():
		return
	var I18n: Script = load(I18N_PATH)
	EditorInterface.get_editor_toaster().push_toast(I18n.t("%d project tools wait for your approval on this machine: Project → Tools → AnvilMcp: approve the project's tools.") % held.size(), EditorToaster.SEVERITY_WARNING)


## Proyecto → Herramientas: las tools del proyecto sin aprobar, con su ruta y su código, y un botón para
## aprobarlas en esta máquina. Es la misma aprobación que da ForgeAgent (KEY_APPROVED).
func _review_held_tools() -> void:
	var I18n: Script = load(I18N_PATH)
	var held: Array = anvil.held_project_tools() if is_instance_valid(anvil) else []
	if held.is_empty():
		EditorInterface.get_editor_toaster().push_toast(I18n.t("No project tools wait for approval."))
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = I18n.t("Approve the project's tools")
	dialog.ok_button_text = I18n.t("Approve on this machine")
	var box := VBoxContainer.new()
	var label := Label.new()
	label.text = I18n.t("These tools come with the project and run inside the editor with your permissions. Read their code: approve them only if you trust it. A tool asks again if its code changes.")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(label)
	var code := TextEdit.new()
	code.editable = false
	code.text = held_text(held)
	code.custom_minimum_size = Vector2(0, 320) * EditorInterface.get_editor_scale()
	code.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(code)
	dialog.add_child(box)
	dialog.confirmed.connect(func() -> void:
		var settings := EditorInterface.get_editor_settings()
		var current: Variant = settings.get_setting(KEY_APPROVED) if settings.has_setting(KEY_APPROVED) else {}
		settings.set_setting(KEY_APPROVED, approved_with(current, held, Time.get_date_string_from_system()))
		anvil.held_project_tools()  # vuelve a mirar la carpeta: las aprobadas se cargan ya
		_refresh_status()
		EditorInterface.get_editor_toaster().push_toast(I18n.t("Approved on this machine: %s. Agents can use them now, with godot.run.") % ", ".join(PackedStringArray(held.map(func(item: Dictionary) -> String: return str(item.name)))))
	)
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible:
			dialog.queue_free()
	)
	EditorInterface.popup_dialog_centered(dialog, Vector2i(720, 0))


## El texto del diálogo: cada tool con su nombre y lo que muestra el loader (ruta y código).
static func held_text(held: Array) -> String:
	var parts: PackedStringArray = []
	for item: Dictionary in held:
		parts.append("godot.%s\n%s" % [item.name, item.command])
	return "\n\n".join(parts)


## Las aprobaciones de la máquina con las de `held` agregadas (clave → fecha), sin tocar `current`.
static func approved_with(current: Variant, held: Array, date: String) -> Dictionary:
	var result: Dictionary = (current as Dictionary).duplicate() if current is Dictionary else {}
	for item: Dictionary in held:
		if not str(item.get("key", "")).is_empty():
			result[str(item.key)] = date
	return result


## Justo antes de correr el juego: el autoload de playtest si lo pidió una tool.
func _build() -> bool:
	return anvil.build() if is_instance_valid(anvil) else true


func _get_plugin_name() -> String:
	return "AnvilMcp"


## Borra la carpeta vieja de la librería común (OLD_COMMON) en `root`. true si la borró.
static func remove_old_common(root: String = "res://") -> bool:
	var dir := root.path_join(OLD_COMMON)
	if not DirAccess.dir_exists_absolute(dir) or DirAccess.open(root).is_link(OLD_COMMON):
		return false
	if FileAccess.get_file_as_string(root.path_join("plugins.lock")).contains(OLD_COMMON + "/"):
		return false
	load(UPDATER_PATH)._remove_tree(ProjectSettings.globalize_path(dir))
	return not DirAccess.dir_exists_absolute(dir)
