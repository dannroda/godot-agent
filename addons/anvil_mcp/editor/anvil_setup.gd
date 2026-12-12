@tool
extends RefCounted
## Registro automático del server MCP `godot` en los clientes de agentes instalados en esta máquina
## y diagnóstico (Doctor) de toda la cadena de conexión de AnvilMcp.

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const McpServer := preload("res://addons/forge_anvil_common/mcp/mcp_server.gd")

const STATUS_OK := "ok"
const STATUS_MISSING := "missing"
const STATUS_OUTDATED := "outdated"
const STATUS_PARSE_ERROR := "parse_error"


static func _env_or(env: Dictionary, key: String, fallback: String = "") -> String:
	if env.has(key):
		return str(env[key])
	return OS.get_environment(key) if OS.has_environment(key) else fallback


static func default_home(env: Dictionary = {}) -> String:
	var home := _env_or(env, "HOME")
	return home if not home.is_empty() else _env_or(env, "USERPROFILE")


## Destinos de configuración MCP de los agentes soportados en esta máquina.
static func agent_targets(home_dir: String = "", env: Dictionary = {}) -> Array[Dictionary]:
	var home := home_dir if not home_dir.is_empty() else default_home(env)
	if home.is_empty():
		return []
	var claude_dir := _env_or(env, "CLAUDE_CONFIG_DIR")
	var claude_path := claude_dir.path_join(".claude.json") if not claude_dir.is_empty() else home.path_join(".claude.json")
	var codex_dir := _env_or(env, "CODEX_HOME", home.path_join(".codex"))
	var xdg_config := _env_or(env, "XDG_CONFIG_HOME", home.path_join(".config"))
	var raw: Array[Dictionary] = [
		{"id": "claude", "name": "Claude Code", "path": claude_path, "detect_dir": claude_dir if not claude_dir.is_empty() else home.path_join(".claude"), "format": "json_mcp_servers", "root_key": "mcpServers"},
		{"id": "agy", "name": "Google Antigravity", "path": home.path_join(".gemini/config/mcp_config.json"), "detect_dir": home.path_join(".gemini"), "format": "json_mcp_servers", "root_key": "mcpServers"},
		{"id": "cursor", "name": "Cursor", "path": home.path_join(".cursor/mcp.json"), "detect_dir": home.path_join(".cursor"), "format": "json_mcp_servers", "root_key": "mcpServers"},
		{"id": "opencode", "name": "OpenCode", "path": xdg_config.path_join("opencode/opencode.json"), "detect_dir": xdg_config.path_join("opencode"), "format": "json_opencode", "root_key": "mcp"},
		{"id": "codex", "name": "Codex", "path": codex_dir.path_join("config.toml"), "detect_dir": codex_dir, "format": "toml_codex", "root_key": "mcp_servers"},
	]
	for item: Dictionary in raw:
		item["detected"] = FileAccess.file_exists(str(item.path)) or DirAccess.dir_exists_absolute(str(item.detect_dir))
	return raw


## Inspecciona el estado de la entrada `godot` en la config de un agente.
static func inspect_agent(target: Dictionary, expected_entry: Dictionary) -> Dictionary:
	var path := str(target.get("path", ""))
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"status": STATUS_MISSING, "detail": path}
	var text := FileAccess.get_file_as_string(path)
	var fmt := str(target.get("format", "json_mcp_servers"))
	if fmt == "toml_codex":
		return _inspect_toml(text, expected_entry, path)
	var parsed: Variant = _parse_json(text)
	if not parsed is Dictionary:
		return {"status": STATUS_PARSE_ERROR, "detail": I18n.t("Invalid JSON in %s") % path}
	var root := parsed as Dictionary
	var section: Variant = root.get(str(target.get("root_key", "mcpServers")))
	if not section is Dictionary or not (section as Dictionary).has(McpServer.SERVER_NAME):
		return {"status": STATUS_MISSING, "detail": path}
	var current: Variant = (section as Dictionary)[McpServer.SERVER_NAME]
	var desired := _entry_for_format(fmt, expected_entry)
	if current is Dictionary and _same_entry(fmt, current as Dictionary, desired):
		return {"status": STATUS_OK, "detail": path}
	return {"status": STATUS_OUTDATED, "detail": path}


## Inserta o actualiza solo la entrada `godot` en la config del agente, preservando el resto.
static func install_agent(target: Dictionary, expected_entry: Dictionary) -> Dictionary:
	var path := str(target.get("path", ""))
	if path.is_empty() or expected_entry.is_empty():
		return {"ok": false, "error": I18n.t("AnvilMcp stdio entry is not ready yet."), "path": path}
	var fmt := str(target.get("format", "json_mcp_servers"))
	if fmt == "toml_codex":
		return _install_toml(path, expected_entry)
	var root: Dictionary = {}
	if FileAccess.file_exists(path):
		var parsed: Variant = _parse_json(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			return {"ok": false, "error": I18n.t("Refusing to overwrite invalid JSON in %s.") % path, "path": path}
		root = (parsed as Dictionary).duplicate(true)
	var root_key := str(target.get("root_key", "mcpServers"))
	var section: Dictionary = (root.get(root_key) as Dictionary).duplicate(true) if root.get(root_key) is Dictionary else {}
	section[McpServer.SERVER_NAME] = _entry_for_format(fmt, expected_entry)
	root[root_key] = section
	var err := _write_atomic(path, JSON.stringify(root, "  ") + "\n")
	if err != OK:
		return {"ok": false, "error": I18n.t("Could not write %s: %s") % [path, error_string(err)], "path": path}
	return {"ok": true, "error": "", "path": path}


## Al abrir el editor: las entradas `godot` nuestras (las que corren el shim) cuyo ejecutable ya no
## existe (se actualizó o borró esa versión de Godot) pasan a este editor, también la por proyecto de
## Claude Code (configs de antes de m13-37). Una que apunta a otro Godot instalado queda: si no, abrir
## proyectos con versiones distintas la cambiaría cada vez. Devuelve los archivos que reescribió.
static func repair_agents(expected_entry: Dictionary, project_path: String, home_dir: String = "", env: Dictionary = {}) -> PackedStringArray:
	var repaired: PackedStringArray = []
	var command := str(expected_entry.get("command", ""))
	if command.is_empty():
		return repaired
	for target: Dictionary in agent_targets(home_dir, env):
		var fmt := str(target.get("format", ""))
		var path := str(target.path)
		if fmt == "toml_codex" or not FileAccess.file_exists(path):
			continue
		var parsed: Variant = _parse_json(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			continue
		var root := parsed as Dictionary
		var changed := false
		var section: Variant = root.get(str(target.root_key))
		if section is Dictionary and _is_broken_shim(fmt, (section as Dictionary).get(McpServer.SERVER_NAME)):
			(section as Dictionary)[McpServer.SERVER_NAME] = _entry_for_format(fmt, expected_entry)
			changed = true
		var projects: Variant = root.get("projects") if target.id == "claude" else null
		var project: Variant = (projects as Dictionary).get(project_path.trim_suffix("/")) if projects is Dictionary else null
		var legacy: Variant = (project as Dictionary).get("mcpServers") if project is Dictionary else null
		if legacy is Dictionary and _is_broken_shim(fmt, (legacy as Dictionary).get(McpServer.SERVER_NAME)):
			(legacy as Dictionary)[McpServer.SERVER_NAME]["command"] = command
			changed = true
		if changed and _write_atomic(path, JSON.stringify(root, "  ") + "\n") == OK:
			repaired.append(path)
	return repaired


static func _is_broken_shim(fmt: String, entry: Variant) -> bool:
	if not entry is Dictionary:
		return false
	var command: Variant = (entry as Dictionary).get("command")
	var args: Variant = (entry as Dictionary).get("args", [])
	if fmt == "json_opencode" and command is Array and not (command as Array).is_empty():
		args = (command as Array).slice(1)
		command = (command as Array)[0]
	return command is String and args is Array and "res://mcp_stdio_shim.gd" in args \
		and str(command).is_absolute_path() and not FileAccess.file_exists(str(command))


## Diagnóstico de la cadena completa de AnvilMcp (Doctor).
static func diagnose(state: Dictionary, expected_entry: Dictionary, home_dir: String = "", env: Dictionary = {}) -> Array[Dictionary]:
	var checks: Array[Dictionary] = []
	var listening := bool(state.get("listening", false))
	checks.append({
		"name": I18n.t("MCP server"),
		"ok": listening,
		"detail": str(state.get("url", "")) if listening else I18n.t("Not listening (check the Output panel)."),
	})
	var shim_ok := not expected_entry.is_empty() and str(expected_entry.get("command", "")).length() > 0
	checks.append({
		"name": I18n.t("Stdio bridge"),
		"ok": shim_ok,
		"detail": str(expected_entry.get("command", "")) if shim_ok else I18n.t("Stdio shim pack could not be prepared."),
	})
	var editor_file := str(state.get("editor_record", ""))
	checks.append({
		"name": I18n.t("Editor registry"),
		"ok": not editor_file.is_empty() and FileAccess.file_exists(editor_file),
		"detail": editor_file if not editor_file.is_empty() else I18n.t("Editor not registered."),
	})
	var conn_path := str(state.get("connection_path", ""))
	checks.append({
		"name": I18n.t("Project connection file"),
		"ok": not conn_path.is_empty() and FileAccess.file_exists(conn_path),
		"detail": conn_path if not conn_path.is_empty() else I18n.t("Not written."),
	})
	for target: Dictionary in agent_targets(home_dir, env):
		if not bool(target.get("detected", false)):
			continue
		var info := inspect_agent(target, expected_entry)
		var status := str(info.get("status", STATUS_MISSING))
		checks.append({
			"name": str(target.name),
			"ok": status == STATUS_OK,
			"detail": "%s (%s)" % [status_label(status), str(target.path)],
		})
	return checks


static func status_label(status: String) -> String:
	match status:
		STATUS_OK:
			return I18n.t("Configured")
		STATUS_OUTDATED:
			return I18n.t("Outdated")
		STATUS_PARSE_ERROR:
			return I18n.t("Invalid config")
		_:
			return I18n.t("Not configured")


static func _entry_for_format(fmt: String, expected_entry: Dictionary) -> Dictionary:
	var cmd := str(expected_entry.get("command", ""))
	var args: Array = expected_entry.get("args", [])
	if fmt == "json_opencode":
		var full: Array = [cmd]
		full.append_array(args)
		return {"type": "local", "command": full}
	return {"command": cmd, "args": args.duplicate()}


static func _same_entry(fmt: String, current: Dictionary, desired: Dictionary) -> bool:
	if fmt == "json_opencode":
		return current.get("type") == desired.get("type") and current.get("command") == desired.get("command")
	return str(current.get("command", "")) == str(desired.get("command", "")) and current.get("args") == desired.get("args")


static func _toml_block(expected_entry: Dictionary) -> String:
	var cmd := _toml_str(str(expected_entry.get("command", "")))
	var quoted_args: PackedStringArray = []
	for arg: Variant in expected_entry.get("args", []):
		quoted_args.append(_toml_str(str(arg)))
	return "[mcp_servers.%s]\ncommand = %s\nargs = [%s]\n" % [McpServer.SERVER_NAME, cmd, ", ".join(quoted_args)]


static func _toml_str(value: String) -> String:
	return "\"%s\"" % value.replace("\\", "\\\\").replace("\"", "\\\"")


static func _inspect_toml(text: String, expected_entry: Dictionary, path: String) -> Dictionary:
	var header := "[mcp_servers.%s]" % McpServer.SERVER_NAME
	if not text.contains(header):
		return {"status": STATUS_MISSING, "detail": path}
	var block := _toml_block(expected_entry).strip_edges()
	return {"status": STATUS_OK if text.contains(block) else STATUS_OUTDATED, "detail": path}


static func _install_toml(path: String, expected_entry: Dictionary) -> Dictionary:
	var existing := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	var header := "[mcp_servers.%s]" % McpServer.SERVER_NAME
	var block := _toml_block(expected_entry)
	var updated := ""
	var start := existing.find(header)
	if start >= 0:
		var next_section := existing.find("\n[", start + header.length())
		var before := existing.left(start).rstrip("\n")
		var after := existing.substr(next_section + 1) if next_section >= 0 else ""
		updated = (before + "\n\n" if not before.is_empty() else "") + block + ("\n" + after if not after.is_empty() else "")
	else:
		updated = (existing.rstrip("\n") + "\n\n" if not existing.strip_edges().is_empty() else "") + block
	var err := _write_atomic(path, updated)
	if err != OK:
		return {"ok": false, "error": I18n.t("Could not write %s: %s") % [path, error_string(err)], "path": path}
	return {"ok": true, "error": "", "path": path}


static func _parse_json(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


static func _write_atomic(path: String, content: String) -> Error:
	var dir_err := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		return dir_err
	var tmp := path + ".anvil.tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(content)
	file.close()
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err
