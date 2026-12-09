@tool
extends EditorPlugin
## Puente desde la 0.4.2 (m13-34). El updater de esa versión extrae addons/godot_agent del último zip
## del release, y desde la 0.5 el agente está en addons/forge_agent (ForgeAgent), las tools del editor
## en addons/anvil_mcp (AnvilMcp) y lo de los dos en addons/forge_anvil_common. El release trae un zip
## aparte, subido último, con solo esta carpeta: un plugin que baja del mismo release lo nuevo, pasa
## el project_config.tres, deja activos ForgeAgent y AnvilMcp, se borra y reinicia el editor.
## No carga ningún otro script: es lo único que hay en addons/godot_agent.
## shortcut: solo sirve para quien actualiza desde la 0.4.2; sacarlo del release cuando nadie quede ahí.

const DOWNLOAD := "https://github.com/dannroda/godot-agent/releases/download/v%s/%s"
const RELEASES := "https://github.com/dannroda/godot-agent/releases"
## Carpeta → zip del release que la trae (con %s, la versión).
const ZIPS := {"forge_agent": "godot-agent-harness-v%s.zip", "forge_anvil_common": "godot-agent-harness-v%s.zip", "anvil_mcp": "anvil-mcp-v%s.zip"}
const OLD_DIR := "res://addons/godot_agent"
const OLD_CFG := "res://addons/godot_agent/plugin.cfg"
const ENABLE: PackedStringArray = ["res://addons/forge_agent/plugin.cfg", "res://addons/anvil_mcp/plugin.cfg"]
## La configuración del proyecto que el updater de la 0.4.2 no pisa: pasa a la carpeta nueva.
const PROJECT_CONFIG := "config/project_config.tres"
const STAGE_DIR := "user://godot_agent/update/bridge"
const TIMEOUT_S := 120.0

var _http: HTTPRequest


func _enter_tree() -> void:
	_ask.call_deferred()


func _get_plugin_name() -> String:
	return "ForgeAgent (update)"


func _ask() -> void:
	var version := own_version()
	var dialog := ConfirmationDialog.new()
	dialog.title = "ForgeAgent %s" % version
	dialog.dialog_text = "Since %s, Godot Agent Harness is two plugins: ForgeAgent (the agent, in addons/forge_agent) and AnvilMcp (the editor tools, in addons/anvil_mcp), with a shared library. Download them from the %s release, enable both and restart the editor? Your project settings come along, and addons/godot_agent is removed." % [version, version]
	dialog.dialog_autowrap = true
	dialog.ok_button_text = "Download and restart"
	dialog.confirmed.connect(_install.bind(version))
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered(Vector2i(560, 0))


func _install(version: String) -> void:
	var stage := ProjectSettings.globalize_path(STAGE_DIR)
	DirAccess.make_dir_recursive_absolute(stage)
	_http = HTTPRequest.new()
	_http.timeout = TIMEOUT_S
	add_child(_http)
	var downloaded := {}
	for folder: String in ZIPS:
		var zip_name: String = ZIPS[folder] % version
		if not downloaded.has(zip_name):
			_http.download_file = stage.path_join(zip_name)
			var error := _http.request(DOWNLOAD % [version, zip_name])
			var result: Array = [error, 0] if error != OK else await _http.request_completed
			if result[0] != OK or result[1] != 200:
				_fail("could not download %s (%s)" % [zip_name, error_string(result[0]) if result[0] != OK else "HTTP %d" % result[1]], version)
				return
			downloaded[zip_name] = true
		var problem := extract_folder(stage.path_join(zip_name), folder, ProjectSettings.globalize_path("res://addons/" + folder), version)
		if not problem.is_empty():
			_fail(problem, version)
			return
	move_project_config(ProjectSettings.globalize_path(OLD_DIR), ProjectSettings.globalize_path("res://addons/forge_agent"))
	ProjectSettings.set_setting("editor_plugins/enabled", enabled_after(ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())))
	ProjectSettings.save()
	remove_tree(ProjectSettings.globalize_path(OLD_DIR))
	# Diferido: acá todavía se está emitiendo request_completed del HTTPRequest, que el reinicio libera.
	EditorInterface.restart_editor.call_deferred(true)


func _fail(problem: String, version: String) -> void:
	push_error("ForgeAgent: %s." % problem)
	var dialog := AcceptDialog.new()
	dialog.title = "ForgeAgent %s" % version
	dialog.dialog_text = "The download failed: %s.\n\nDownload godot-agent-harness-v%s.zip and anvil-mcp-v%s.zip from %s, unzip both into the project, delete addons/godot_agent and enable ForgeAgent and AnvilMcp in Project Settings → Plugins." % [problem, version, version, RELEASES]
	dialog.dialog_autowrap = true
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered(Vector2i(560, 0))


static func own_version() -> String:
	var config := ConfigFile.new()
	config.load(OLD_CFG)
	return str(config.get_value("plugin", "version", ""))


## Los plugins activos después del cambio: sin el viejo, con ForgeAgent y AnvilMcp.
static func enabled_after(enabled: PackedStringArray) -> PackedStringArray:
	var result: PackedStringArray = []
	for path: String in enabled:
		if path != OLD_CFG:
			result.append(path)
	for path: String in ENABLE:
		if not path in result:
			result.append(path)
	return result


## Copia el project_config.tres de la carpeta vieja a la nueva si la nueva no tiene uno (rutas absolutas),
## con la ruta de su script en la carpeta nueva.
static func move_project_config(old_dir: String, new_dir: String) -> void:
	var source := old_dir.path_join(PROJECT_CONFIG)
	var target := new_dir.path_join(PROJECT_CONFIG)
	if not FileAccess.file_exists(source) or FileAccess.file_exists(target):
		return
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file:  # el .tres nombra su script en la carpeta vieja
		file.store_string(FileAccess.get_file_as_string(source).replace(OLD_DIR + "/", "res://addons/forge_agent/"))
		file.close()


static func remove_tree(path: String) -> void:
	for file: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in DirAccess.get_directories_at(path):
		remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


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
