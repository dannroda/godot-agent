@tool
extends RefCounted
## m13-33: cada plugin anda sin el otro.
## - forge: con AnvilMcp deshabilitado, una sesión del agente falso arranca y responde y mcpServers no
##   trae el server godot; al volver a habilitar AnvilMcp, ForgeAgent se engancha y lo vuelve a ofrecer.
## - anvil: con ForgeAgent deshabilitado, mcp_check entero contra el server de AnvilMcp. Sin ForgeAgent las tools
##   de escritura preguntarían en un diálogo del editor: el check pone un authorizer que aprueba.

const McpCheck := preload("mcp_check.gd")
const AgentProcess := preload("res://addons/forge_anvil_common/transport/agent_process.gd")
const AgentProfile := preload("res://addons/forge_agent/core/agent_profile.gd")
const FORGE := "forge_agent"
const ANVIL := "anvil_mcp"
const MAIN_PLUGIN_SCRIPT := "res://addons/forge_agent/agent_plugin.gd"

var failures: Array[String] = []
var _tree: SceneTree


func _expect(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func _wait(condition: Callable, seconds: float = 20.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await _tree.process_frame
	return condition.call()


static func _has_godot(servers: Array) -> bool:
	return servers.any(func(entry: Dictionary) -> bool: return str(entry.get("name", "")) == "godot")


## `dev` es el plugin de dev: da el dock y el plugin de ForgeAgent.
func run_forge(tree: SceneTree, dev: Object) -> Array[String]:
	_tree = tree
	EditorInterface.set_plugin_enabled(ANVIL, false)
	await _wait(func() -> bool: return not Engine.has_meta(&"anvil_mcp"), 10.0)
	_expect(not Engine.has_meta(&"anvil_mcp"), "AnvilMcp deshabilitado saca su meta")
	var plugin: Object = dev.call(&"_find_by_script", MAIN_PLUGIN_SCRIPT)
	var dock: Control = dev.call(&"_find_dock")
	if plugin == null or dock == null:
		failures.append("no se encontró el plugin de ForgeAgent o su dock")
		EditorInterface.set_plugin_enabled(ANVIL, true)
		return failures
	_expect(plugin.get(&"_anvil") == null, "ForgeAgent soltó a AnvilMcp")
	_expect(not _has_godot(plugin.call(&"_mcp_servers")), "sin AnvilMcp, mcpServers no trae godot")
	_expect(str(dock.get(&"_controller").call(&"system_prompt")).contains("are not installed in this editor"), "sin AnvilMcp, el prompt dice que no hay tools godot.*")
	var model: Object = dock.get(&"_model")
	var profile := AgentProfile.from_dict({
		"id": "fake", "display_name": "Agente falso", "command": OS.get_executable_path(),
		"args": ["--headless", "--no-header", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/fake_agent.gd", "--", "--scenario=res://tests/scripts/basic.json"],
	})
	if not await dock.get(&"_controller").call(&"start", profile):
		failures.append("sin AnvilMcp no arrancó la sesión: %s" % model.get(&"failure_message"))
	else:
		dock.call(&"_on_submitted", "Hola")
		var answered: bool = await _wait(func() -> bool: return not model.call(&"is_busy") and (model.call(&"entries") as Array).any(func(e: Variant) -> bool: return e.get(&"kind") == 1))
		_expect(answered, "sin AnvilMcp el agente responde")
	EditorInterface.set_plugin_enabled(ANVIL, true)
	await _wait(func() -> bool: return plugin.get(&"_anvil") != null, 10.0)
	_expect(plugin.get(&"_anvil") != null, "con AnvilMcp de vuelta, ForgeAgent se engancha")
	_expect(_has_godot(plugin.call(&"_mcp_servers")), "con AnvilMcp de vuelta, mcpServers trae godot")
	return failures


func run_anvil(tree: SceneTree) -> Array[String]:
	_tree = tree
	EditorInterface.set_plugin_enabled(FORGE, false)
	await _wait(func() -> bool: return not EditorInterface.is_plugin_enabled(FORGE), 10.0)
	if not Engine.has_meta(&"anvil_mcp"):
		failures.append("sin ForgeAgent, AnvilMcp no publicó su meta")
	else:
		var anvil: Object = Engine.get_meta(&"anvil_mcp")
		_expect(not anvil.get(&"authorizer").is_valid(), "sin ForgeAgent, AnvilMcp no tiene el authorizer de ForgeAgent")
		anvil.set(&"authorizer", func(_caller: String, _group: String, _title: String, _description: String) -> bool: return true)
		failures.append_array(await McpCheck.new().run(tree))
		# Un agente externo: el archivo de conexión trae la URL de este arranque, y la config stdio llega
		# al server leyéndolo.
		var connection: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://.godot/anvil_mcp/connection.json"))
		_expect(connection is Dictionary and str(connection.get("url")) == str(anvil.call(&"url")), "el archivo de conexión trae la URL de AnvilMcp")
		var config: Variant = JSON.parse_string(str(anvil.call(&"external_config")))
		var entry: Dictionary = config.get("mcpServers", {}).get("godot", {}) if config is Dictionary else {}
		_expect(not str(entry).contains(str(connection.get("token", "-")) if connection is Dictionary else "-"), "la config para pegar no lleva el token")
		await _check_stdio(entry)
		var asked := [0]
		anvil.set(&"authorizer", func(_caller: String, _group: String, _title: String, _description: String) -> bool:
			asked[0] += 1
			return false)
		_expect(bool(await anvil.call(&"_authorize", "external", "read", "t", "d")), "una lectura de un agente externo pasa sin preguntar")
		_expect(asked[0] == 0, "las llamadas de un agente externo no pasan por el authorizer del cliente")
		anvil.set(&"authorizer", Callable())
	EditorInterface.set_plugin_enabled(FORGE, true)
	return failures


## La entrada stdio de la config para otro agente: initialize y tools/list por el shim.
func _check_stdio(entry: Dictionary) -> void:
	if entry.is_empty():
		failures.append("no hay config stdio para otro agente")
		return
	var process := AgentProcess.new()
	var lines: Array[String] = []
	process.line_received.connect(func(line: String) -> void: lines.append(line))
	# Sin env (m13-37): el shim encuentra este editor por el directorio de trabajo, que es el proyecto.
	if not process.start(str(entry.command), PackedStringArray(entry.args), entry.get("env", {})):
		failures.append("el shim de la config stdio no arrancó: %s" % process.last_error())
		return
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "alone-check", "version": "1"}}}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "method": "notifications/initialized"}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}))
	await _wait(func() -> bool: return lines.size() >= 2)
	_expect(lines.size() == 2 and str(lines[1]).contains("project_info"), "la config stdio llega al server (initialize y tools/list): %s" % [lines])
	# Una escritura esperando el diálogo de permiso no frena una lectura por el mismo shim.
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "rename_node", "arguments": {"node_path": "Nope", "new_name": "Nope2"}}}))
	await _wait(func() -> bool: return _permission_dialog() != null)
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "project_info", "arguments": {}}}))
	await _wait(func() -> bool: return lines.any(func(line: String) -> bool: return line.contains("\"id\":4")))
	_expect(lines.any(func(line: String) -> bool: return line.contains("\"id\":4")) and not lines.any(func(line: String) -> bool: return line.contains("\"id\":3")), "la lectura responde mientras la escritura espera el permiso: %s" % [lines.slice(2)])
	var dialog := _permission_dialog()
	if dialog:
		dialog.get_cancel_button().pressed.emit()
	await _wait(func() -> bool: return lines.any(func(line: String) -> bool: return line.contains("\"id\":3")))
	_expect(lines.any(func(line: String) -> bool: return line.contains("\"id\":3") and line.contains("Permission denied")), "y la escritura recibe el rechazo: %s" % [lines.slice(2)])
	process.stop()


func _permission_dialog() -> ConfirmationDialog:
	for found: Node in _tree.root.find_children("*", "ConfirmationDialog", true, false):
		if (found as ConfirmationDialog).visible and (found as ConfirmationDialog).title.begins_with("AnvilMcp"):
			return found
	return null
