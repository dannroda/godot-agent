@tool
extends Node
## Puente desde la 0.4.2 (m13-33, D63). El updater de esa versión extrae solo addons/godot_agent, y
## desde la separación el agente necesita addons/forge_anvil_common (y las tools del editor están en
## addons/anvil_mcp). Si falta la librería común, plugin.gd carga esto en lugar de agent_plugin.gd: ofrece
## bajar del mismo release lo que falta, lo instala, habilita AnvilMcp y reinicia el editor. No carga
## ningún otro script: todo lo demás del addon depende de la librería que falta.
## shortcut: solo hace falta para quien actualiza desde la 0.4.2; se borra cuando nadie quede ahí.

const DOWNLOAD := "https://github.com/dannroda/godot-agent/releases/download/v%s/%s"
const RELEASES := "https://github.com/dannroda/godot-agent/releases"
## Carpeta que falta → zip del release que la trae (con %s, la versión).
const ZIPS := {"forge_anvil_common": "godot-agent-harness-v%s.zip", "anvil_mcp": "anvil-mcp-v%s.zip"}
const COMMON_MARK := "res://addons/forge_anvil_common/version.cfg"
const ANVIL_CFG := "res://addons/anvil_mcp/plugin.cfg"
const STAGE_DIR := "user://godot_agent/update/missing_parts"
const TIMEOUT_S := 120.0

var _plugin: EditorPlugin
var _http: HTTPRequest


func _init(plugin: EditorPlugin) -> void:
	_plugin = plugin


static func needed() -> bool:
	return not FileAccess.file_exists(COMMON_MARK)


## Lo que plugin.gd le pide a agent_plugin.gd, en versión inerte.
static func has_main_screen() -> bool:
	return false


static func plugin_name() -> String:
	return "Agent"


static func plugin_icon() -> Texture2D:
	return null


func build() -> bool:
	return true


func make_visible(_visible: bool) -> void:
	pass


## Las carpetas que faltan, en el orden en que se instalan.
static func missing() -> PackedStringArray:
	var result: PackedStringArray = []
	if needed():
		result.append("forge_anvil_common")
	if not FileAccess.file_exists(ANVIL_CFG):
		result.append("anvil_mcp")
	return result


func _ready() -> void:
	var version := own_version()
	var folders := missing()
	var dialog := ConfirmationDialog.new()
	dialog.title = "Godot Agent Harness %s" % version
	dialog.dialog_text = "Since this version, the editor tools are a separate plugin (AnvilMcp) and both use a shared library. The update didn't bring them: download %s from the %s release, enable AnvilMcp and restart the editor?" % ["addons/" + " and addons/".join(folders), version]
	dialog.dialog_autowrap = true
	dialog.ok_button_text = "Download and restart"
	dialog.confirmed.connect(_install.bind(version, folders))
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered(Vector2i(560, 0))


func _install(version: String, folders: PackedStringArray) -> void:
	var stage := ProjectSettings.globalize_path(STAGE_DIR)
	DirAccess.make_dir_recursive_absolute(stage)
	_http = HTTPRequest.new()
	_http.timeout = TIMEOUT_S
	add_child(_http)
	for folder: String in folders:
		var zip_name: String = ZIPS[folder] % version
		_http.download_file = stage.path_join(zip_name)
		var error := _http.request(DOWNLOAD % [version, zip_name])
		var result: Array = [error, 0] if error != OK else await _http.request_completed
		if result[0] != OK or result[1] != 200:
			_fail("could not download %s (%s)" % [zip_name, error_string(result[0]) if result[0] != OK else "HTTP %d" % result[1]], version)
			return
		var problem := extract_folder(stage.path_join(zip_name), folder, ProjectSettings.globalize_path("res://addons/" + folder), version)
		if not problem.is_empty():
			_fail(problem, version)
			return
	if "anvil_mcp" in folders:
		var enabled: PackedStringArray = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
		if not ANVIL_CFG in enabled:
			enabled.append(ANVIL_CFG)
			ProjectSettings.set_setting("editor_plugins/enabled", enabled)
			ProjectSettings.save()
	EditorInterface.restart_editor(true)


func _fail(problem: String, version: String) -> void:
	push_error("Godot Agent Harness: %s." % problem)
	var dialog := AcceptDialog.new()
	dialog.title = "Godot Agent Harness %s" % version
	dialog.dialog_text = "The download failed: %s.\n\nDownload godot-agent-harness-v%s.zip and anvil-mcp-v%s.zip from %s, unzip both into the project and restart the editor." % [problem, version, version, RELEASES]
	dialog.dialog_autowrap = true
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered(Vector2i(560, 0))


static func own_version() -> String:
	var config := ConfigFile.new()
	config.load("res://addons/godot_agent/plugin.cfg")
	return str(config.get_value("plugin", "version", ""))


## Extrae `addons/<folder>/` del zip a `dest` y comprueba que diga `version` (plugin.cfg o version.cfg).
## "" si anduvo; si no, qué falló.
static func extract_folder(zip_path: String, folder: String, dest: String, version: String) -> String:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return "%s is not a valid zip" % zip_path.get_file()
	var prefix := "addons/%s/" % folder
	var files: Dictionary = {}
	for name: String in reader.get_files():
		var relative := name.trim_prefix(prefix)
		if name.begins_with(prefix) and not name.ends_with("/") and not relative.contains("..") and not relative.is_absolute_path():
			files[relative] = reader.read_file(name)
	reader.close()
	var config := ConfigFile.new()
	var marker: String = "plugin.cfg" if files.has("plugin.cfg") else "version.cfg"
	if not files.has(marker) or config.parse(PackedByteArray(files[marker]).get_string_from_utf8()) != OK or str(config.get_value("plugin", "version", "")) != version:
		return "%s doesn't have %s %s" % [zip_path.get_file(), prefix, version]
	for relative: String in files:
		var target := dest.path_join(relative)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file == null:
			return "could not write %s" % target
		file.store_buffer(files[relative])
		file.close()
	return ""
