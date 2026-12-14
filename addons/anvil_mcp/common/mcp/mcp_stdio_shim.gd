extends SceneTree
## Shim stdio → HTTP para agentes que no soportan MCP por HTTP (spec §4.3). Lee mensajes JSON-RPC por
## stdin (uno por línea), los reenvía por POST al server MCP del editor y escribe las respuestas en
## stdout. Corre desde un .pck propio (StdioShimInstaller): no carga nada del proyecto del usuario.
##
## Con GODOT_AGENT_MCP_URL y GODOT_AGENT_MCP_TOKEN (las pestañas de ForgeAgent) va siempre a ese server.
## Si no, busca el editor solo (m13-37) en el registro que AnvilMcp deja en el directorio de datos del
## editor, un archivo por editor abierto:
## - El proyecto: GODOT_AGENT_PROJECT, el de GODOT_AGENT_MCP_CONNECTION (las configs de antes) o el que
##   contiene el directorio de trabajo del agente. Sin proyecto, el único que tenga un editor abierto.
## - De ese proyecto, el editor con ventana más nuevo. Si no hay, lanza un editor headless que solo
##   atiende lectura y diagnóstico, lo mantiene vivo renovando su .keep, y deja de usarlo cuando se abre
##   el editor de verdad. El headless reescribe el layout del proyecto: se guarda antes y se restaura.
## - La tool `editors` la contesta el shim: lista los editores de todos los proyectos y cambia a otro.
## Cuando cambia el editor en uso, avisa con notifications/tools/list_changed.

## Sube con cada cambio del shim: un addon más viejo no reemplaza uno más nuevo (StdioShimInstaller).
const REVISION := 3
const STDIN_BUFFER := 1 << 20
const TIMEOUT_MS := 600000  # una tool puede esperar un permiso del usuario
const POLL_MS := 5
const STREAM_CUT := "the editor closed the event stream before the tool answered (the editor or the addon restarted, or it took too long)"
const WATCH_MS := 2000
## Lo que espera una llamada a que arranque el headless: la primera vez importa el proyecto entero.
const OFFLINE_WAIT_MS := 120000
## Lo que tarda como mucho el headless en irse cuando el shim lo suelta; después se mata.
const OFFLINE_EXIT_MS := 15000
const OFFLINE_ARG := "--anvil-offline"
const EDITORS_DIR := "godot_agent/anvil_editors"
const ANVIL_PLUGIN := "res://addons/anvil_mcp/plugin.cfg"
const LAYOUT := ".godot/editor/editor_layout.cfg"
const CACHE_DIR := "user://cache"
const LIST_CHANGED := "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/tools/list_changed\"}"
const EDITORS_TOOL := "editors"
const EDITORS_SCHEMA := {
	"name": EDITORS_TOOL,
	"title": "Godot editors",
	"description": "List the Godot editors with AnvilMcp open on this machine (every project) and which one the godot tools use. With `pid`, use that editor. With `project` (a folder inside a Godot project), use that project: its newest editor, or a headless read-only editor if none is open. By default the tools use the project the agent runs in.",
	"inputSchema": {"type": "object", "properties": {
		"pid": {"type": "integer", "description": "Use the editor with this process id."},
		"project": {"type": "string", "description": "Use this Godot project (absolute path)."},
	}},
	"annotations": {"readOnlyHint": true},
}

var _thread: Thread
var _done: bool = false
var _host: String = ""
var _port: int = 0
var _path: String = "/mcp"
var _token: String = ""
var _session_id: String = ""
var _client: HTTPClient
## "host:port" del editor al que está conectado _client: si cambia el editor en uso, se reconecta.
var _client_target: String = ""
## Cada tools/call va en un hilo con su conexión: una tool que espera un permiso no frena las demás.
var _workers: Array[Thread] = []
## Recursivo (Mutex de Godot): _watch corre en el hilo principal y desde `editors`.
var _lock := Mutex.new()
static var _print_lock := Mutex.new()

# --- buscar el editor (sin URL fija) ---
var _discover: bool = false
var _project: String = ""  # el proyecto en uso ("" = ninguno)
var _pinned: int = 0  # pid elegido con `editors` (0 = el más nuevo del proyecto)
var _target_pid: int = 0
var _init_line: String = ""  # el initialize del cliente, para repetirlo en cada editor nuevo
var _client_ready: bool = false
var _next_watch: int = 0
enum OfflineState { IDLE, WANTED, STARTING, RUNNING }
const OFFLINE_STATE_TRANSITIONS: Dictionary = {
	OfflineState.IDLE: [OfflineState.WANTED],
	OfflineState.WANTED: [OfflineState.IDLE, OfflineState.STARTING],
	OfflineState.STARTING: [OfflineState.RUNNING, OfflineState.IDLE],
	OfflineState.RUNNING: [OfflineState.IDLE],
}

var _offline_state: OfflineState = OfflineState.IDLE
var _offline_pid: int = 0
var _offline_project: String = ""
var _offline_deadline: int = 0
var _offline_error: String = ""
## Headless que se soltaron y todavía no se fueron: pid → {project, kill_at, restore}.
var _leaving: Dictionary = {}
var _quitting: bool = false
## Nombres de tools marcadas `readOnlyHint: true` en el último tools/list (para reintentar una vez si reinicia el editor).
var _readonly_tools: Dictionary = {}


func _initialize() -> void:
	var url := OS.get_environment("GODOT_AGENT_MCP_URL")
	if not url.is_empty() or not OS.get_environment("GODOT_AGENT_MCP_TOKEN").is_empty():
		_set_target(url, OS.get_environment("GODOT_AGENT_MCP_TOKEN"))
		if _host.is_empty() or _port <= 0 or _token.is_empty():
			printerr("mcp_stdio_shim: GODOT_AGENT_MCP_URL or GODOT_AGENT_MCP_TOKEN is missing")
			quit(2)
			return
	else:
		_discover = true
		_project = _initial_project()
		_watch()
	_thread = Thread.new()
	_thread.start(_pump)


func _process(_delta: float) -> bool:
	if _discover and Time.get_ticks_msec() >= _next_watch:
		_next_watch = Time.get_ticks_msec() + WATCH_MS
		_watch()
	_lock.lock()
	var finished := _workers.filter(func(worker: Thread) -> bool: return not worker.is_alive())
	for worker: Thread in finished:
		_workers.erase(worker)
	var working := not _workers.is_empty()
	var done := _done
	if done and not working and not _quitting:
		# El agente cerró: se suelta el headless y se espera que se vaya, para restaurar el layout.
		_quitting = true
		if _offline_pid > 0:
			_release_offline()
	var leaving := not _leaving.is_empty()
	_lock.unlock()
	for worker: Thread in finished:
		worker.wait_to_finish()
	if done and _thread and not working:
		_thread.wait_to_finish()
		_thread = null
	return done and not working and not leaving


func _set_offline_state(next: OfflineState) -> void:
	if _offline_state == next:
		return
	if not next in OFFLINE_STATE_TRANSITIONS.get(_offline_state, []):
		push_warning("OfflineState: unexpected transition %s -> %s" % [OfflineState.keys()[_offline_state], OfflineState.keys()[next]])
	_offline_state = next


func _mark_done() -> void:
	_lock.lock()
	_done = true
	_lock.unlock()


## Thread: stdin → POST → stdout. Lo que no es tools/call va en orden por la conexión compartida.
func _pump() -> void:
	while true:
		var line := OS.read_string_from_stdin(STDIN_BUFFER).strip_edges()
		if line.is_empty():
			# El cliente nunca manda líneas vacías: vacío es EOF.
			_mark_done()
			return
		var message: Variant = JSON.parse_string(line)
		var method: String = str(message.get("method", "")) if message is Dictionary else ""
		if method == "tools/call" or (_discover and method == "tools/list"):
			var worker := Thread.new()
			_lock.lock()
			_workers.append(worker)
			_lock.unlock()
			worker.start(_answer.bind(line, message, false))
		else:
			_answer(line, message, true)


func _answer(line: String, message: Variant, shared: bool) -> void:
	if _discover and message is Dictionary and _answer_here(line, message):
		return
	var reply := _post(line, shared)
	var status: int = reply[0]
	var body: String = reply[1]
	# Si el editor reinició en medio de una lectura, reconectar y reintentar una vez (nunca mutaciones).
	if _discover and status != 200 and status != 202 and _is_readonly_call(message):
		_watch()
		if _await_target(OFFLINE_WAIT_MS):
			reply = _post(line, shared)
			status = reply[0]
			body = reply[1]
	if status == 200 and not body.is_empty():
		_print(body)
	elif status != 202 and message is Dictionary and message.has("id"):
		var error := {"code": -32603, "message": "Editor MCP server: HTTP %d %s" % [status, body.left(200)]}
		_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.id), "error": error}))


## Lo que el shim contesta sin pasarlo tal cual al editor. true si ya respondió.
func _answer_here(line: String, message: Dictionary) -> bool:
	var params: Dictionary = message.get("params") if message.get("params") is Dictionary else {}
	match str(message.get("method", "")):
		"initialize":
			_lock.lock()
			_init_line = line
			_lock.unlock()
			_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.get("id")), "result": _initialize_result(line, params)}))
			return true
		"notifications/initialized":
			_client_ready = true
			return true
		"ping":
			_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.get("id")), "result": {}}))
			return true
		"tools/list":
			_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.get("id")), "result": {"tools": _tools(line)}}))
			return true
		"tools/call":
			if params.get("name") == EDITORS_TOOL:
				return _reply(message, _editors_tool(params.get("arguments") if params.get("arguments") is Dictionary else {}))
			# El editor en uso se pudo haber cerrado desde la última vuelta de _watch.
			_watch()
			if not _await_target(OFFLINE_WAIT_MS):
				return _reply(message, {"content": [{"type": "text", "text": _no_editor_text()}], "isError": true})
			return false
	return false


func _reply(message: Dictionary, result: Dictionary) -> bool:
	_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.get("id")), "result": result}))
	return true


## La respuesta del editor si hay uno; si no, la última que dio (guardada), para que el cliente no dé
## el server por caído. Siempre con listChanged: el shim avisa cuando cambia de editor.
func _initialize_result(line: String, params: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	if _has_target():
		var reply := _post(line, true, false)
		var parsed: Variant = JSON.parse_string(reply[1]) if reply[0] == 200 else null
		if parsed is Dictionary and parsed.get("result") is Dictionary:
			result = parsed.result
			_write_cache("initialize.json", result)
	if result.is_empty():
		var cached: Variant = _read_cache("initialize.json")
		result = cached if cached is Dictionary else {
			"protocolVersion": str(params.get("protocolVersion", "2025-06-18")),
			"serverInfo": {"name": "godot", "title": "AnvilMcp", "version": ""},
			"instructions": "AnvilMcp (godot.* tools of the Godot editor). Call editors to list or pick an editor, methods to discover extra tools, run to call them, and batch for atomic multi-step edits.",
		}
	result["capabilities"] = {"tools": {"listChanged": true}}
	return result


## Las tools del editor en uso (guardadas por proyecto para cuando no hay editor) y `editors`.
func _tools(line: String) -> Array:
	var cache_name := "tools-%s.json" % _project.md5_text()
	var cached: Variant = _read_cache(cache_name)
	# Sin nada guardado, se espera al editor (o al headless) para dar la lista de verdad.
	if _has_target() or (not cached is Array and _await_target(OFFLINE_WAIT_MS)):
		var reply := _post(line, false)
		var parsed: Variant = JSON.parse_string(reply[1]) if reply[0] == 200 else null
		if parsed is Dictionary and parsed.get("result") is Dictionary and parsed.result.get("tools") is Array:
			cached = parsed.result.tools
			_write_cache(cache_name, cached)
	var tools: Array = cached.duplicate() if cached is Array else []
	_record_readonly(tools)
	tools.append(EDITORS_SCHEMA)
	return tools


func _record_readonly(tools: Array) -> void:
	var found: Dictionary = {}
	for item: Variant in tools:
		if item is Dictionary:
			var ann: Variant = (item as Dictionary).get("annotations")
			if ann is Dictionary and bool((ann as Dictionary).get("readOnlyHint", false)):
				found[str((item as Dictionary).get("name", ""))] = true
	_lock.lock()
	_readonly_tools = found
	_lock.unlock()


func _is_readonly_call(message: Variant) -> bool:
	if not message is Dictionary or str((message as Dictionary).get("method", "")) != "tools/call":
		return false
	var params: Variant = (message as Dictionary).get("params")
	if not params is Dictionary:
		return false
	var tool_name := str((params as Dictionary).get("name", ""))
	_lock.lock()
	var ok := _readonly_tools.has(tool_name)
	_lock.unlock()
	return ok


func _editors_tool(args: Dictionary) -> Dictionary:
	var note := ""
	var failed := false
	_lock.lock()
	if int(args.get("pid", 0)) > 0:
		var pid := int(args.pid)
		var entry: Dictionary = {}
		for editor: Dictionary in _editors():
			if int(editor.pid) == pid:
				entry = editor
		if entry.is_empty():
			note = "No Godot editor with AnvilMcp has pid %d." % pid
			failed = true
		else:
			_pinned = pid
			_project = str(entry.project)
			note = "The godot tools now use the editor %d (%s)." % [pid, _project]
	elif not str(args.get("project", "")).is_empty():
		var project := project_of(str(args.project))
		if project.is_empty():
			note = "%s isn't inside a Godot project." % args.project
			failed = true
		else:
			_pinned = 0
			_project = project
			note = "The godot tools now use the project %s." % project
	_next_watch = 0
	_watch()
	_lock.unlock()
	# Al cambiar a un proyecto sin editor, se espera el headless: la próxima llamada ya anda.
	if not failed and not _project.is_empty() and str(args.get("project", "")) != "" and not _await_target(OFFLINE_WAIT_MS):
		note += " " + _no_editor_text()
	var text := (note + "\n\n" if not note.is_empty() else "") + _listing()
	return {"content": [{"type": "text", "text": text}], "isError": failed}


func _listing() -> String:
	_lock.lock()
	var editors := _editors()
	var lines: PackedStringArray = []
	for editor: Dictionary in editors:
		var since := Time.get_datetime_string_from_unix_time(int(editor.get("started", 0)) + int(Time.get_time_zone_from_system().bias) * 60, true)
		lines.append("%s pid %d · %s · Godot %s · open since %s%s" % ["»" if int(editor.pid) == _target_pid else " ", int(editor.pid),
			editor.project, editor.get("godot", "?"), since, " · headless, read-only (the editor isn't open)" if editor.get("offline", false) else ""])
	var project := _project
	_lock.unlock()
	var text := "Godot editors with AnvilMcp on this machine (» is the one the godot tools use):\n" + "\n".join(lines) if not lines.is_empty() else "No Godot editor with AnvilMcp is open on this machine."
	return text + "\n" + ("Project in use: %s" % project if not project.is_empty() else "No project in use: the agent isn't running inside a Godot project. Pass `project` to pick one.")


# --- el editor en uso -----------------------------------------------------------------------------

func _has_target() -> bool:
	_lock.lock()
	var ready := _port > 0
	_lock.unlock()
	return ready


## true cuando hay un editor en uso. Si no hay, pide el headless y lo espera hasta `wait_ms`.
func _await_target(wait_ms: int) -> bool:
	_lock.lock()
	var waits := not _project.is_empty() or _pinned > 0
	if _port <= 0 and waits:
		if _offline_state == OfflineState.IDLE:
			_set_offline_state(OfflineState.WANTED)
		_offline_error = ""
		_next_watch = 0
	_lock.unlock()
	var deadline := Time.get_ticks_msec() + (wait_ms if waits else 0)
	while true:
		_lock.lock()
		var ready := _port > 0
		var failed := not _offline_error.is_empty()
		var done := _done
		_lock.unlock()
		if ready:
			return true
		if failed or Time.get_ticks_msec() >= deadline or done:
			return false
		OS.delay_msec(50)
	return false


func _no_editor_text() -> String:
	_lock.lock()
	var error := _offline_error
	var project := _project
	var editors := _editors()
	_lock.unlock()
	if not error.is_empty():
		return error
	if not project.is_empty():
		return "The headless editor for %s didn't start in time: it may still be importing the project. Call the tool again in a minute, or ask the user to open the project in the Godot editor." % project
	if editors.is_empty():
		return "No Godot editor with AnvilMcp is open, and the agent isn't running inside a Godot project. Ask the user to open the project in the Godot editor, or call godot.%s with the project's folder." % EDITORS_TOOL
	return "Godot editors are open in several projects and the agent isn't running inside any of them: call godot.%s with `project` or `pid` to pick one.\n\n%s" % [EDITORS_TOOL, _listing()]


## Elige el editor en uso y cuida el headless propio. En el hilo principal cada WATCH_MS, y desde `editors`.
func _watch() -> void:
	_lock.lock()
	var editors := _editors()
	var chosen := _choose(editors)
	var project := _project if not _project.is_empty() else str(chosen.get("project", ""))
	if _offline_pid > 0:
		var mine: bool = editors.any(func(editor: Dictionary) -> bool: return int(editor.pid) == _offline_pid)
		if mine and _offline_state == OfflineState.STARTING:
			_set_offline_state(OfflineState.RUNNING)
		var unneeded: bool = _offline_project != project or (not chosen.is_empty() and not chosen.get("offline", false))
		var exited := _offline_state == OfflineState.RUNNING and not mine
		if unneeded or exited:
			_release_offline()
		elif _offline_state == OfflineState.STARTING and Time.get_ticks_msec() > _offline_deadline:
			_offline_error = "The headless editor for %s didn't start (Godot %s). Ask the user to open the project in the Godot editor." % [_offline_project, _binary_for(_offline_project)]
			_release_offline()
		else:
			_keep(_offline_pid)
	if chosen.is_empty() and _offline_state == OfflineState.WANTED and _offline_pid == 0 and not project.is_empty() and not _quitting:
		_launch_offline(project)
	_check_leaving(editors)
	var pid := int(chosen.get("pid", 0))
	var changed := pid != _target_pid
	if changed:
		_target_pid = pid
		_set_target(str(chosen.get("url", "")), str(chosen.get("token", "")))
		_session_id = ""
	var notify := changed and _client_ready
	_lock.unlock()
	if notify:
		_print(LIST_CHANGED)


## Los editores vivos, el más nuevo primero. Borra los archivos de los que ya no escuchan (se cayeron).
func _editors() -> Array[Dictionary]:
	var dir := editors_dir()
	var found: Array[Dictionary] = []
	for file: String in DirAccess.get_files_at(dir):
		if not file.ends_with(".json"):
			continue
		var entry: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(file)))
		if not entry is Dictionary or str(entry.get("token", "")).is_empty():
			continue
		if listening(str(entry.get("url", ""))):
			found.append(entry)
		else:
			DirAccess.remove_absolute(dir.path_join(file))
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("started", 0)) > int(b.get("started", 0)))
	return found


## El elegido con `editors` si sigue abierto; si no, el más nuevo con ventana del proyecto en uso, o
## uno headless. Sin proyecto, solo si todos los abiertos son del mismo.
func _choose(editors: Array[Dictionary]) -> Dictionary:
	if _pinned > 0:
		for editor: Dictionary in editors:
			if int(editor.pid) == _pinned:
				return editor
		_pinned = 0
	var project := _project
	if project.is_empty():
		var projects: Dictionary = {}
		for editor: Dictionary in editors:
			projects[str(editor.project)] = true
		if projects.size() != 1:
			return {}
		project = projects.keys()[0]
	var headless: Dictionary = {}
	for editor: Dictionary in editors:
		if str(editor.project) != project:
			continue
		if not editor.get("offline", false):
			return editor
		if headless.is_empty() or int(editor.pid) == _offline_pid:
			headless = editor
	return headless


# --- el headless ----------------------------------------------------------------------------------

func _launch_offline(project: String) -> void:
	if not FileAccess.get_file_as_string(project.path_join("project.godot")).contains(ANVIL_PLUGIN):
		_offline_error = "AnvilMcp isn't enabled in %s, so there's no editor to use. Ask the user to open the project in the Godot editor and enable AnvilMcp in Project → Project Settings → Plugins." % project
		return
	var backup := _layout_backup(project)
	if not FileAccess.file_exists(backup) and FileAccess.file_exists(project.path_join(LAYOUT)):
		DirAccess.make_dir_recursive_absolute(backup.get_base_dir())
		DirAccess.copy_absolute(project.path_join(LAYOUT), backup)
	# --quiet: el headless hereda el stdout del shim, que es el canal MCP. Sus errores van por stderr.
	var pid := OS.create_process(_binary_for(project), ["--editor", "--headless", "--quiet", "--no-header", "--path", project, "--", OFFLINE_ARG])
	if pid <= 0:
		_offline_error = "Couldn't start a headless Godot editor for %s (%s). Ask the user to open the project in the Godot editor." % [project, _binary_for(project)]
		_set_offline_state(OfflineState.IDLE)
		_restore_layout(project)
		return
	_offline_pid = pid
	_offline_project = project
	_set_offline_state(OfflineState.STARTING)
	_offline_deadline = Time.get_ticks_msec() + OFFLINE_WAIT_MS
	_keep(pid)


## Deja de renovar su .keep: el headless se va solo (lo mira cada 2 s). Si no se fue en OFFLINE_EXIT_MS,
## se mata. El layout se restaura cuando ya no está.
func _release_offline() -> void:
	DirAccess.remove_absolute(editors_dir().path_join("%d.keep" % _offline_pid))
	_leaving[_offline_pid] = {"project": _offline_project, "kill_at": Time.get_ticks_msec() + OFFLINE_EXIT_MS, "restore": true}
	_offline_pid = 0
	_offline_project = ""
	_set_offline_state(OfflineState.IDLE)


func _check_leaving(editors: Array[Dictionary]) -> void:
	for pid: int in _leaving.keys():
		var project := str(_leaving[pid].project)
		# Si se abrió el editor de verdad, el layout es el suyo (lo guarda al cerrar): no se restaura,
		# aunque ya se haya cerrado otra vez cuando el headless termina de irse.
		if editors.any(func(editor: Dictionary) -> bool: return str(editor.project) == project and not editor.get("offline", false)):
			_leaving[pid].restore = false
		var gone := not FileAccess.file_exists(editors_dir().path_join("%d.json" % pid)) \
				and not editors.any(func(editor: Dictionary) -> bool: return int(editor.pid) == pid)
		if not gone and Time.get_ticks_msec() < int(_leaving[pid].kill_at):
			continue
		if not gone:
			OS.kill(pid)
			DirAccess.remove_absolute(editors_dir().path_join("%d.json" % pid))
		var restore: bool = _leaving[pid].restore
		_leaving.erase(pid)
		if restore:
			_restore_layout(project)
		else:
			DirAccess.remove_absolute(_layout_backup(project))


func _keep(pid: int) -> void:
	var file := FileAccess.open(editors_dir().path_join("%d.keep" % pid), FileAccess.WRITE)
	if file:
		file.store_string(str(OS.get_process_id()))
		file.close()


func _layout_backup(project: String) -> String:
	return editors_dir().path_join("layout-%s.cfg" % project.md5_text())


func _restore_layout(project: String) -> void:
	var backup := _layout_backup(project)
	if FileAccess.file_exists(backup):
		DirAccess.copy_absolute(backup, project.path_join(LAYOUT))
		DirAccess.remove_absolute(backup)


## El binario del último editor con ventana que abrió el proyecto (AnvilMcp lo anota), o este.
static func _binary_for(project: String) -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(project.path_join(".godot/anvil_mcp/editor.json")))
	var binary := str(data.get("executable", "")) if data is Dictionary else ""
	return binary if not binary.is_empty() and FileAccess.file_exists(binary) else OS.get_executable_path()


# --- dónde y qué ----------------------------------------------------------------------------------

## Donde AnvilMcp deja el registro: el directorio de datos del editor (AcpRegistry.editor_data_dir).
static func editors_dir() -> String:
	var data := OS.get_data_dir().path_join("godot" if OS.get_name() in ["Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD"] else "Godot")
	return data.path_join(EDITORS_DIR)


static func _initial_project() -> String:
	var named := OS.get_environment("GODOT_AGENT_PROJECT")
	var connection := OS.get_environment("GODOT_AGENT_MCP_CONNECTION")
	if named.is_empty() and not connection.is_empty():
		named = connection.get_base_dir().get_base_dir().get_base_dir()  # <proyecto>/.godot/anvil_mcp/connection.json
	if named.is_empty():
		var here := DirAccess.open(".")
		# Las configs de antes corren el shim con --path: el directorio de trabajo es el del shim.
		if here == null or not ProjectSettings.globalize_path("res://").is_empty():
			return ""
		named = here.get_current_dir()
	return project_of(named)


## La carpeta del proyecto de Godot que contiene `dir` (la que tiene project.godot), o "".
static func project_of(dir: String) -> String:
	var current := dir.simplify_path()
	while not current.is_empty():
		if FileAccess.file_exists(current.path_join("project.godot")):
			return current.trim_suffix("/")
		var parent := current.get_base_dir()
		if parent == current:
			break
		current = parent
	return ""


func _read_cache(file_name: String) -> Variant:
	var path := CACHE_DIR.path_join(file_name)
	return JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null


func _write_cache(file_name: String, data: Variant) -> void:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var file := FileAccess.open(CACHE_DIR.path_join(file_name), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(data))
		file.close()


## Una línea entera de stdout por mensaje, aunque escriban varios hilos.
static func _print(text: String) -> void:
	_print_lock.lock()
	print(text)
	_print_lock.unlock()


func _set_target(url: String, token: String) -> void:
	var without_scheme := url.trim_prefix("http://")
	var host_port := without_scheme.get_slice("/", 0)
	_host = host_port.get_slice(":", 0)
	_port = int(host_port.get_slice(":", 1))
	_path = "/" + without_scheme.get_slice("/", 1) if without_scheme.contains("/") else "/mcp"
	_token = token


## El id como vino: JSON.parse_string da float, y «5.0» no es el id 5 para un cliente que los tipa.
static func json_id(id: Variant) -> Variant:
	if id is float and is_equal_approx(id, roundf(id)):
		return int(id)
	return id


## Si algo acepta conexiones en el puerto de `url` (127.0.0.1): rechaza enseguida si no. McpPublication
## también lo usa.
static func listening(url: String) -> bool:
	var port := url.get_slice("://", 1).get_slice("/", 0).get_slice(":", 1).to_int()
	if port <= 0:
		return false
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host("127.0.0.1", port) != OK:
		return false
	var deadline := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < deadline:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		OS.delay_msec(5)
	var connected := peer.get_status() == StreamPeerTCP.STATUS_CONNECTED
	peer.disconnect_from_host()
	return connected


## Devuelve [status, body]. status 0 si no se pudo conectar. `shared`: por la conexión del hilo de
## stdin; si no, por una propia que se cierra al terminar. `with_session`: en un editor nuevo, antes
## repite el initialize del cliente (el editor anota quién es).
func _post(body: String, shared: bool = true, with_session: bool = true) -> Array:
	if _discover and with_session and _session_id.is_empty() and not _init_line.is_empty():
		_post(_init_line, false, false)
	var client: HTTPClient = null
	for attempt in 2:
		client = _connected(_client if shared else client)
		if shared:
			_client = null  # vuelve al final si la respuesta llegó entera
		if client == null:
			continue
		var headers: PackedStringArray = [
			"Content-Type: application/json",
			"Accept: application/json, text/event-stream",
			"Authorization: Bearer " + _token,
		]
		if not _session_id.is_empty():
			headers.append("Mcp-Session-Id: " + _session_id)
		if client.request(HTTPClient.METHOD_POST, _path, headers, body) != OK:
			client = null
			continue
		var deadline := Time.get_ticks_msec() + TIMEOUT_MS
		while client.get_status() == HTTPClient.STATUS_REQUESTING and Time.get_ticks_msec() < deadline:
			client.poll()
			OS.delay_msec(POLL_MS)
		if not client.has_response():
			client = null
			continue
		var status := client.get_response_code()
		var response_headers := client.get_response_headers_as_dictionary()
		var event_stream := false
		for key: String in response_headers:
			if key.to_lower() == "mcp-session-id":
				_lock.lock()
				_session_id = str(response_headers[key])
				_lock.unlock()
			elif key.to_lower() == "content-type":
				event_stream = str(response_headers[key]).begins_with("text/event-stream")
		var data := PackedByteArray()
		var pending := PackedByteArray()
		var answered: Array = [false]
		while client.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < deadline:
			client.poll()
			var chunk := client.read_response_body_chunk()
			if chunk.is_empty():
				OS.delay_msec(POLL_MS)
			elif event_stream:
				# Una tool larga (m11-47): cada evento (progreso y al final la respuesta) sale apenas
				# llega, y el plazo se cuenta desde el último.
				deadline = Time.get_ticks_msec() + TIMEOUT_MS
				pending.append_array(chunk)
				pending = _print_events(pending, answered)
			else:
				data.append_array(chunk)
		if event_stream:
			client = null
			# El stream se cortó antes de la respuesta (el editor se cerró o recargó el addon, o venció
			# el plazo): el cliente recibe un error para ese id en vez de esperarlo para siempre.
			if not answered[0]:
				return [0, STREAM_CUT]
			return [202, ""]
		if shared:
			_client = client
		if status == 404:
			_session_id = ""  # el editor reinició el server: se repite el initialize en la próxima
		return [status, data.get_string_from_utf8()]
	if _discover and not _has_target():
		return [0, _no_editor_text()]
	return [0, "could not connect to the editor"]


## Escribe en stdout el `data` de cada evento SSE completo de `bytes` (los separa una línea vacía;
## los comentarios no) y devuelve los bytes del evento que todavía no terminó. Se decodifica solo
## hasta el último evento completo: un chunk puede cortar un carácter UTF-8. `answered[0]` pasa a
## true cuando sale la respuesta (un mensaje con id y result o error), no solo progreso.
static func _print_events(bytes: PackedByteArray, answered: Array = [false]) -> PackedByteArray:
	var last := -1
	for i in range(bytes.size() - 1, 0, -1):
		if bytes[i] == 10 and (bytes[i - 1] == 10 or (bytes[i - 1] == 13 and i >= 3 and bytes[i - 2] == 10)):
			last = i
			break
	if last < 0:
		return bytes
	var text := bytes.slice(0, last + 1).get_string_from_utf8().replace("\r\n", "\n")
	for event: String in text.split("\n\n", false):
		var lines: PackedStringArray = []
		for line: String in event.split("\n"):
			if line.begins_with("data:"):
				lines.append(line.trim_prefix("data:").strip_edges(true, false))
		if not lines.is_empty():
			var data := "\n".join(lines)
			var parsed: Variant = JSON.parse_string(data)
			if parsed is Dictionary and parsed.has("id") and (parsed.has("result") or parsed.has("error")):
				answered[0] = true
			_print(data)
	return bytes.slice(last + 1)


## `client` si sigue conectado al editor en uso; si no, uno nuevo conectado a ese editor, o null.
func _connected(client: HTTPClient) -> HTTPClient:
	_lock.lock()
	var host := _host
	var port := _port
	_lock.unlock()
	var target := "%s:%d" % [host, port]
	if client and client.get_status() == HTTPClient.STATUS_CONNECTED and _client_target == target:
		return client
	if host.is_empty() or port <= 0:
		return null
	client = HTTPClient.new()
	if client.connect_to_host(host, port) != OK:
		return null
	var deadline := Time.get_ticks_msec() + 5000
	while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING] and Time.get_ticks_msec() < deadline:
		client.poll()
		OS.delay_msec(POLL_MS)
	_client_target = target
	return client if client.get_status() == HTTPClient.STATUS_CONNECTED else null
