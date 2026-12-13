@tool
extends Node
## AnvilMcp: el server MCP "godot" con las tools del editor (spec §5). Arma el registro, los proveedores,
## el debugger del playtest y el server, y los apaga. Funciona con cualquier agente: un cliente que
## corre en el mismo editor (el dock del agente) se engancha por la API de abajo, que se publica en
## Engine.get_meta(META). Ningún cliente hace preload de este archivo.
##
## Handshake: AnvilMcp publica `Engine.set_meta(META, self)` y, si ya hay un cliente, llama
## `Engine.get_meta(CLIENT_META).call(self)`; al irse, lo llama con null. El cliente hace lo mismo
## al revés: deja su Callable en CLIENT_META y, si AnvilMcp ya está, se engancha.

const ToolRegistry := preload("tool_registry.gd")
const McpServer := preload("res://addons/forge_anvil_common/mcp/mcp_server.gd")
const McpPublication := preload("res://addons/forge_anvil_common/mcp/mcp_publication.gd")
const StdioShimInstaller := preload("res://addons/forge_anvil_common/mcp/stdio_shim_installer.gd")
const ProjectToolLoader := preload("project_tool_loader.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const EditorAccess := preload("editor_access.gd")
const ReadTools := preload("tools/read_tools.gd")
const CodeTools := preload("tools/code_tools.gd")
const MapTools := preload("tools/map_tools.gd")
const DebugTools := preload("tools/debug_tools.gd")
const ApiTools := preload("tools/api_tools.gd")
const ProjectTools := preload("tools/project_tools.gd")
const AssetTools := preload("tools/asset_tools.gd")
const FileTools := preload("tools/file_tools.gd")
const ModelTools := preload("tools/model_tools.gd")
const ResourceTools := preload("tools/resource_tools.gd")
const TilemapTools := preload("tools/tilemap_tools.gd")
const ValidateTools := preload("tools/validate_tools.gd")
const AnimationTools := preload("tools/animation_tools.gd")
const DiagnosticTools := preload("tools/diagnostic_tools.gd")
const SceneEditTools := preload("tools/scene_edit_tools.gd")
const BakeTools := preload("tools/bake_tools.gd")
const ExportTools := preload("tools/export_tools.gd")
const RunTools := preload("tools/run_tools.gd")
const ProfileTools := preload("tools/profile_tools.gd")
const TestTools := preload("tools/test_tools.gd")
const BatchTools := preload("tools/batch_tools.gd")
const AssetStore := preload("res://addons/forge_anvil_common/core/asset_store.gd")
const PlaytestDebugger := preload("res://addons/forge_anvil_common/playtest/playtest_debugger.gd")
const PlaytestAutoload := preload("res://addons/forge_anvil_common/playtest/playtest_autoload.gd")
const ErrorCollector := preload("res://addons/forge_anvil_common/editor/error_collector.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const AddonVersion := preload("res://addons/forge_anvil_common/core/addon_version.gd")
const EditorUndo := preload("../editor/editor_undo.gd")

## Sube cuando un cambio de la API rompe a un cliente; el cliente no se engancha a otra versión.
const VERSION := 1
const META := &"anvil_mcp"
const CLIENT_META := &"anvil_mcp_client"
const SERVER_NAME := McpServer.SERVER_NAME
## Lo que tarda como mucho una tool que escribe en esperar a que el editor termine de importar (m14-02).
const IMPORT_WAIT_S := 8
## Sin un cliente que pida permiso: leer y diagnosticar pasan; lo demás se pregunta en el editor.
const AUTO_ALLOWED: PackedStringArray = [ToolGroups.GROUP_READ, ToolGroups.GROUP_DIAGNOSTICS]
## Modos de permiso para agentes externos (EditorSettings, nunca en project.godot).
const MODE_ASK := "ask"
const MODE_AUTO := "auto"
## En modo Auto pasan además las ediciones, ejecución, ajustes y tools del proyecto ya aprobadas.
## restart_editor y addons siguen preguntando.
const AUTO_MODE_ALLOWED: PackedStringArray = [
	ToolGroups.GROUP_READ,
	ToolGroups.GROUP_DIAGNOSTICS,
	ToolGroups.GROUP_EDIT_SCENE,
	ToolGroups.GROUP_EDIT_FILES,
	ToolGroups.GROUP_RUN,
	ToolGroups.GROUP_PROJECT,
	ToolGroups.GROUP_PROJECT_TOOLS,
]
const PROMPT_TIMEOUT_S := 300
## El caller de un agente externo (D63): su token se guarda entre arranques y sus llamadas preguntan
## en el diálogo de AnvilMcp aunque haya un cliente, porque no son de ninguna pestaña.
const EXTERNAL_CALLER := "external"
const EXTERNAL_TOKEN_PATH := "user://anvil_mcp/external_token"
## Cómo se conecta otro agente (addons/anvil_mcp/CONNECT.md lo explica): la URL de este arranque, el token
## y las entradas mcpServers listas. En .godot/, que git y el export dejan afuera; solo para el usuario.
const CONNECTION_PATH := "res://.godot/anvil_mcp/connection.json"
## Los editores con AnvilMcp abiertos en esta máquina, un archivo por proceso (m13-37): el shim stdio
## busca acá el del proyecto del agente. En el directorio de datos del editor, solo para el usuario.
const EDITORS_DIR := "godot_agent/anvil_editors"
## El binario del último editor con ventana que abrió el proyecto: el shim lanza el headless con ese.
const EDITOR_BINARY_PATH := "res://.godot/anvil_mcp/editor.json"
## Con este argumento (después de `--`) el shim lanza un editor headless de solo lectura, para cuando el
## editor no está abierto. Se cierra solo si aparece el editor de verdad o el shim deja de renovar su
## archivo .keep durante OFFLINE_KEEP_S.
const OFFLINE_ARG := "--anvil-offline"
const OFFLINE_KEEP_S := 20
const OFFLINE_NOTE := "EDITOR_CLOSED: the Godot editor isn't open in this project, so godot.* runs in a headless read-only editor, and godot.%s needs the real one (it changes the project, runs the game or asks for permission). Ask the user to open the project in the Godot editor, then call it again."
const PROMPT_TEXT_CHARS := 1500

# --- señales para el cliente ------------------------------------------------------------------------

## Una línea para el registro (canal: "mcp", "proc", "state"). `raw`: el detalle (JSON) si lo hay.
signal log_line(channel: StringName, message: String, raw: String)
## Una sesión repite la misma llamada con el mismo resultado (m11-79).
signal tool_loop(caller: String, seen: Dictionary)
## Una tool de edición commiteó un paso de undo (`info` sirve para undo()).
signal edit_action(tool_name: String, args: Dictionary, info: Dictionary)
## Una tool escribió un archivo (ruta absoluta).
signal file_written(abs_path: String, old_text: String, new_text: String)
signal regressions_finished(results: Array)
## Algo cambió en las tools del proyecto (una nueva o editada queda sin aprobar).
signal project_tools_changed
## El juego abrió, paró en el debugger o cerró su sesión de debug.
signal game_started
signal game_breaked
signal game_stopped

# --- configuración (antes de start) -----------------------------------------------------------------

var port: int = 0
var max_output_chars: int = 0
var max_image_side: int = 0
var compact: bool = false
var project_tools_dir: String = ""
## Callable(key: String) -> bool: el comando o la tool del proyecto está aprobada en esta máquina.
var is_approved: Callable = func(_key: String) -> bool: return false
## Callable() -> Array: los checks del proyecto (godot.run_tests).
var turn_checks: Callable = func() -> Array: return []
## Callable() -> String: "ask" o "auto" para agentes externos (EditorSettings de esta máquina).
var external_mode_provider: Callable = func() -> String: return MODE_ASK
## Callable(mode: String) -> void: guarda el modo elegido desde el diálogo de permiso.
var external_mode_setter: Callable

# --- hooks del cliente (opcionales; sin cliente, AnvilMcp decide solo) -------------------------------------

## Callable(caller, group, title, description) -> bool (puede ser async). Pide permiso para una llamada.
var authorizer: Callable
## Callable(caller, tool_name, group, args) -> String (async): "" para seguir; si no, el motivo.
var guard: Callable
## Callable(caller, tool_name, args) -> String: antes del permiso; "" para seguir.
var precheck: Callable
## Callable(caller, tool_name, args) -> String: una nota al final del resultado.
var result_note: Callable
## Callable(abs_path) -> Variant: el texto sin guardar de un script abierto, o null.
var unsaved_buffer: Callable
## Callable(supervise: bool, reason: String) -> String: reinicia el editor ("" si arrancó).
var restarter: Callable
## Callable() -> String: lo que se pierde al reiniciar.
var restart_note: Callable
## Callable() -> bool: el autoload de playtest también en los runs manuales.
var playtest_on_manual_runs: Callable = func() -> bool: return false

# --- internos (los checks de dev los leen; un cliente usa los métodos) ---------------------------------

## Lanzado por el shim stdio sin el editor abierto (OFFLINE_ARG): solo atiende lectura y diagnóstico.
var offline: bool = false
var registry: ToolRegistry
var server: McpServer
var errors: ErrorCollector
var debugger: PlaytestDebugger
var map_tools: MapTools
var diagnostics: DiagnosticTools
var test_tools: TestTools
var export_tools: ExportTools
var run_tools: RunTools
var debug_tools: DebugTools
var profile_tools: ProfileTools
var project_tools: ProjectToolLoader
var _plugin: EditorPlugin
var _store: AssetStore
var _batch_tools: BatchTools
## Grupos que el usuario permitió hasta reiniciar el editor, desde el diálogo propio.
var _grants: Dictionary = {}
## La configuración propia de AnvilMcp, para volver a ella cuando el cliente se va (release_client).
var _own_defaults: Dictionary = {}


func _init(plugin: EditorPlugin) -> void:
	_plugin = plugin
	name = "AnvilMcp"


## Lo del log que el server, el registro y run_tools escriben con `agent_log.add`.
func add(channel: StringName, message: String, raw: String = "") -> void:
	log_line.emit(channel, message, raw)


func start() -> void:
	AddonVersion.warn_if_mismatched("AnvilMcp", "res://addons/anvil_mcp/plugin.cfg", EditorInterface.get_editor_toaster().push_toast.bind(EditorToaster.SEVERITY_WARNING))
	offline = OFFLINE_ARG in OS.get_cmdline_user_args()
	_own_defaults = {"turn_checks": turn_checks, "playtest_on_manual_runs": playtest_on_manual_runs, "is_approved": is_approved,
		"max_output_chars": max_output_chars, "max_image_side": max_image_side, "compact": compact, "project_tools_dir": project_tools_dir}
	PlaytestAutoload.remove_orphan(_plugin)
	debugger = PlaytestDebugger.new()
	# El juego ya leyó project.godot cuando su sesión de debug arranca: el autoload se quita ahí.
	debugger.session_started.connect(remove_playtest_autoload)
	debugger.session_stopped.connect(remove_playtest_autoload)
	# Las instancias extra de run_scene (m11-50) lo registran otra vez justo antes de lanzarse.
	debugger.instance_event.connect(func(_instance: int, event: String) -> void:
		if event in ["started", "stopped"]:
			remove_playtest_autoload())
	_plugin.add_debugger_plugin(debugger)
	errors = ErrorCollector.new()
	errors.start()
	registry = ToolRegistry.new()
	registry.agent_log = self
	registry.max_output_chars = max_output_chars
	registry.max_image_side = max_image_side
	registry.compact = compact
	registry.session_authorizer = _authorize
	registry.guard = _guard
	registry.precheck = func(caller: String, tool_name: String, args: Dictionary = {}) -> String:
		if offline and tool_group(tool_name, args) not in AUTO_ALLOWED:
			return OFFLINE_NOTE % tool_name
		return str(precheck.call(caller, tool_name, args)) if precheck.is_valid() else ""
	registry.result_note = func(caller: String, tool_name: String, args: Dictionary) -> String:
		return str(result_note.call(caller, tool_name, args)) if result_note.is_valid() else ""
	registry.error_mark = errors.mark
	registry.loop_exempt = RunTools.playtest_guards
	registry.tool_loop.connect(func(caller: String, seen: Dictionary) -> void: tool_loop.emit(caller, seen))
	registry.errors_since = errors.entries_since
	_register_tools()
	_start_project_tools()
	server = McpServer.new()
	server.registry = registry
	server.agent_log = self
	server.describer = func(caller: String, tool_name: String, args: Dictionary) -> Dictionary:
		return registry.describe(tool_name, args) if caller == McpPublication.APP_CALLER else {}
	add_child(server)
	if server.start(port) == OK:
		var external := external_token()
		if not external.is_empty():
			server.add_session_token(external, EXTERNAL_CALLER)
			if not offline and _write_connection(external) != OK:
				add(&"mcp", "could not write %s: other agents can't find this server" % CONNECTION_PATH)
			if _register_editor(external) != OK:
				add(&"mcp", "could not write in %s: the stdio bridge won't find this editor" % editors_dir())
		# El headless no se publica: la app aparte y las configs viejas tienen que ver un editor de verdad.
		if offline:
			_watch_offline()
		else:
			_remember_binary()
			if McpPublication.publish(EditorAccess.project_path(), server.url(), server.session_token(McpPublication.APP_CALLER)) != OK:
				add(&"mcp", "could not publish the MCP for the separate window")
	Engine.set_meta(META, self)
	if Engine.has_meta(CLIENT_META):
		(Engine.get_meta(CLIENT_META) as Callable).call(self)


func _register_tools() -> void:
	registry.register_provider(ReadTools.new())
	# dependencies (m11-78) va por godot.methods: el núcleo de la lista compacta queda como estaba.
	registry.mark_extended(PackedStringArray(["dependencies"]))
	map_tools = MapTools.new()
	map_tools.editor_focus = _editor_focus
	registry.register_provider(map_tools)
	# read_function (m11-83), find_symbols y find_references (m11-82) en la lista corta: navegar el
	# código sin la shell ni leer archivos enteros.
	var code_tools := CodeTools.new()
	code_tools.unsaved_buffer = _unsaved_buffer
	registry.register_provider(code_tools)
	var api_tools := ApiTools.new()
	api_tools.doc_cache_path = ApiTools.editor_doc_cache_path()
	registry.register_provider(api_tools, true)
	diagnostics = DiagnosticTools.new()
	diagnostics.setup(errors, EditorAccess.project_path())
	registry.register_provider(diagnostics)
	# Solo las usa un proyecto con GDExtension (m19-01): no gastan contexto en los demás.
	# restart_editor sirve en cualquier proyecto (m12-54): plugins, ajustes que piden reinicio.
	registry.mark_extended(PackedStringArray(["build_extension", "test_extension", "install_extension"]))
	# Lambdas sobre los campos y no sobre locales: capturarlas armaría un ciclo registro → tool → lambda →
	# registro, que no se libera al apagar el plugin (plugin_cycle).
	diagnostics.restarter = func(supervise: bool, reason: String) -> String:
		return str(restarter.call(supervise, reason)) if restarter.is_valid() else "The editor can't be restarted from here."
	diagnostics.restart_note = func() -> String: return str(restart_note.call()) if restart_note.is_valid() else ""
	var on_action := func(tool_name: String, args: Dictionary, info: Dictionary) -> void:
		if _batch_tools:
			_batch_tools.record_edit_action(info)
		edit_action.emit(tool_name, args, info)
	var on_written := func(abs_path: String, old_text: String = "", new_text: String = "") -> void: file_written.emit(abs_path, old_text, new_text)
	var edit_tools := SceneEditTools.new()
	edit_tools.on_action = on_action
	registry.register_provider(edit_tools)
	registry.register_provider(ProjectTools.new(), true)
	var asset_tools := AssetTools.new()
	_store = AssetStore.new()
	add_child(_store)
	asset_tools.store = _store
	registry.register_provider(asset_tools, true)
	var file_tools := FileTools.new()
	file_tools.on_file_written = on_written
	file_tools.unsaved_buffer = _unsaved_buffer
	registry.register_provider(file_tools, true)
	var model_tools := ModelTools.new()
	model_tools.on_file_written = on_written
	registry.register_provider(model_tools, true)
	registry.register_provider(ResourceTools.new(), true)
	var tilemap_tools := TilemapTools.new()
	tilemap_tools.on_action = on_action
	registry.register_provider(tilemap_tools, true)
	registry.register_provider(ValidateTools.new(), true)
	test_tools = TestTools.new()
	test_tools.checks = func() -> Array: return turn_checks.call()
	test_tools.is_approved = func(key: String) -> bool: return is_approved.call(key)
	# La carpeta del proyecto del editor, como los checks: la clave es la misma en una copia aparte.
	test_tools.project_dir = ProjectSettings.globalize_path("res://")
	test_tools.log_line = func(text: String) -> void: add(&"proc", text)
	registry.register_provider(test_tools)
	var animation_tools := AnimationTools.new()
	animation_tools.on_action = on_action
	registry.register_provider(animation_tools, true)
	var bake_tools := BakeTools.new()
	bake_tools.on_action = on_action
	registry.register_provider(bake_tools, true)
	export_tools = ExportTools.new()
	registry.register_provider(export_tools, true)
	_batch_tools = BatchTools.new()
	_batch_tools.registry_provider = _batch_registry
	registry.register_provider(_batch_tools)
	_register_game_tools()


func _batch_registry() -> ToolRegistry:
	return registry


## run_scene y game_*, el debugger y el profiler: lo que corre el juego.
func _register_game_tools() -> void:
	run_tools = RunTools.new()
	run_tools.setup(errors, debugger)
	run_tools.max_image_side = max_image_side
	run_tools.cleanup = remove_playtest_autoload
	run_tools.register_autoload = func(first: bool) -> void: PlaytestAutoload.register(_plugin, first)
	run_tools.agent_log = self
	run_tools.regressions_finished.connect(func(results: Array) -> void: regressions_finished.emit(results))
	registry.register_provider(run_tools)
	# Después de run_tools.setup: cuando llega la señal, run_tools ya decidió quién lanzó el run.
	debugger.session_started.connect(func() -> void: game_started.emit())
	debugger.session_breaked.connect(func() -> void: game_breaked.emit())
	debugger.session_stopped.connect(func() -> void: game_stopped.emit())
	debug_tools = DebugTools.new()
	debug_tools.setup(run_tools, debugger)
	debug_tools.caller = func() -> String: return registry.current_caller if registry else ""
	debug_tools.user_breakpoints = func() -> PackedStringArray: return EditorInterface.get_script_editor().get_breakpoints()
	var debugger_node := editor_debugger_node()
	if debugger_node:
		debugger_node.connect(&"breakpoint_toggled", _on_editor_breakpoint_toggled)
	registry.register_provider(debug_tools)
	registry.mark_extended(RunTools.GAME_TOOLS)
	# m13-27: lee el profiler por una API interna del editor; sin ella, la tool contesta por qué no puede.
	profile_tools = ProfileTools.new()
	profile_tools.setup(run_tools, debugger)
	registry.register_provider(profile_tools, true)


func _start_project_tools() -> void:
	project_tools = ProjectToolLoader.new()
	project_tools.dir = ProjectToolLoader.resolve_dir(project_tools_dir)
	# La carpeta del proyecto del editor, no la de una copia aparte: la clave es la misma en las dos.
	project_tools.project_dir = ProjectSettings.globalize_path("res://")
	project_tools.is_approved = func(key: String) -> bool: return is_approved.call(key)
	# Lambdas sobre el campo, no el registro: el registro guarda el loader.
	project_tools.reserved = func(tool_name: String) -> bool: return registry != null and registry.is_builtin(tool_name)
	project_tools.log_line = func(text: String) -> void: add(&"mcp", text)
	project_tools.undo_redo = EditorInterface.get_editor_undo_redo()
	registry.project_tools = project_tools
	project_tools.changed.connect(_on_project_tools_changed)
	var filesystem := EditorInterface.get_resource_filesystem()
	if not filesystem.filesystem_changed.is_connected(_on_project_tools_changed):
		filesystem.filesystem_changed.connect(_on_project_tools_changed)


func stop() -> void:
	if Engine.get_meta(META, null) == self:
		Engine.remove_meta(META)
		if Engine.has_meta(CLIENT_META):
			(Engine.get_meta(CLIENT_META) as Callable).call(null)
	if server:
		McpPublication.remove(EditorAccess.project_path())
		DirAccess.remove_absolute(editors_dir().path_join("%d.json" % OS.get_process_id()))
		# Solo si es el de este editor: otro abierto en el mismo proyecto lo pudo haber reescrito.
		var connection: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONNECTION_PATH)) if FileAccess.file_exists(CONNECTION_PATH) else null
		if not connection is Dictionary or int(connection.get("pid", 0)) == OS.get_process_id():
			DirAccess.remove_absolute(ProjectSettings.globalize_path(CONNECTION_PATH))
		server.stop()
		server.queue_free()
		server = null
	if errors:
		errors.stop()
		errors = null
	# El índice del mapa se arma en un worker: cortarlo y esperarlo antes de que se descargue el addon.
	if map_tools:
		map_tools.wait()
		map_tools = null
	registry = null
	project_tools = null
	if test_tools:
		test_tools.stop()
		test_tools = null
	if export_tools:
		export_tools.stop()
		export_tools = null
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem and filesystem.filesystem_changed.is_connected(_on_project_tools_changed):
		filesystem.filesystem_changed.disconnect(_on_project_tools_changed)
	diagnostics = null
	if profile_tools:
		profile_tools.shutdown()
		profile_tools = null
	var debugger_node := editor_debugger_node()
	if debugger_node and debugger_node.is_connected(&"breakpoint_toggled", _on_editor_breakpoint_toggled):
		debugger_node.disconnect(&"breakpoint_toggled", _on_editor_breakpoint_toggled)
	debug_tools = null
	if debugger:
		_plugin.remove_debugger_plugin(debugger)
		debugger = null
	if run_tools:
		run_tools.editor_watch.stop()
	run_tools = null
	if _store:
		_store.queue_free()
		_store = null
	PlaytestAutoload.unregister(_plugin)


## Justo antes de correr el juego (EditorPlugin._build): alta del autoload de playtest si el run lo pidió
## una tool (run_scene) o si el cliente lo activa también para los runs manuales (spec §6).
func build() -> bool:
	if (run_tools != null and run_tools.harness_requested) or bool(playtest_on_manual_runs.call()):
		PlaytestAutoload.register(_plugin)
	return true


# --- API del cliente --------------------------------------------------------------------------------

## El cliente se desengancha: sus hooks se van y vuelve lo que AnvilMcp tenía al arrancar.
func release_client() -> void:
	for hook: StringName in [&"authorizer", &"guard", &"precheck", &"result_note", &"unsaved_buffer", &"restarter", &"restart_note"]:
		set(hook, Callable())
	turn_checks = _own_defaults.turn_checks
	playtest_on_manual_runs = _own_defaults.playtest_on_manual_runs
	is_approved = _own_defaults.is_approved
	configure(_own_defaults.max_output_chars, _own_defaults.max_image_side, _own_defaults.compact, _own_defaults.project_tools_dir)


## VERSION, para el cliente que no puede leer la constante (no hace preload de este archivo).
func api_version() -> int:
	return VERSION


func is_listening() -> bool:
	return server != null and server.is_listening()


func url() -> String:
	return server.url() if is_listening() else ""


func listening_port() -> int:
	return server.port() if is_listening() else 0


## El token de los agentes externos: se crea la primera vez y queda en user:// solo para el usuario
## (0600). "" si no se pudo guardar.
static func external_token() -> String:
	var path := ProjectSettings.globalize_path(EXTERNAL_TOKEN_PATH)
	var saved := FileAccess.get_file_as_string(path).strip_edges() if FileAccess.file_exists(path) else ""
	if saved.length() >= 32:
		return saved
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.set_unix_permissions(path.get_base_dir(), 448)  # 0o700
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.close()
	FileAccess.set_unix_permissions(path, 384)  # 0o600, antes de escribir el token
	var created := Crypto.new().generate_random_bytes(24).hex_encode()
	file = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(created)
	file.close()
	return created


## La config `mcpServers` para otro agente (Proyecto → Herramientas): la de stdio, que lee la URL y el
## token del archivo de conexión y por eso sigue andando después de reiniciar el editor. "" si el
## server no escucha.
func external_config() -> String:
	if not is_listening() or not FileAccess.file_exists(CONNECTION_PATH):
		return ""
	return JSON.stringify({"mcpServers": {SERVER_NAME: stdio_entry()}}, "  ")


## La entrada stdio (formato mcpServers: command, args) que sirve en cualquier proyecto y entre
## arranques: el shim busca el editor del proyecto donde corre el agente (m13-37). {} si el shim no se
## pudo preparar.
static func stdio_entry() -> Dictionary:
	var args := StdioShimInstaller.shim_args()
	if args.is_empty():
		return {}
	return {"command": OS.get_executable_path(), "args": Array(args)}


static func editors_dir() -> String:
	return McpPublication.AcpRegistry.editor_data_dir().path_join(EDITORS_DIR)


## Este editor en el registro que lee el shim stdio.
func _register_editor(external: String) -> Error:
	return McpPublication.write_private(editors_dir().path_join("%d.json" % OS.get_process_id()), JSON.stringify({
		"project": EditorAccess.project_path(),
		"url": url(),
		"token": external,
		"pid": OS.get_process_id(),
		"offline": offline,
		"started": int(Time.get_unix_time_from_system()),
		"godot": Engine.get_version_info().string,
	}))


func _remember_binary() -> void:
	var file := FileAccess.open(EDITOR_BINARY_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"executable": OS.get_executable_path(), "godot": Engine.get_version_info().string}))
		file.close()


func _watch_offline() -> void:
	add(&"mcp", "headless read-only editor for an agent: only the tools that read or diagnose run")
	var timer := Timer.new()
	timer.wait_time = 2.0
	timer.timeout.connect(_check_offline)
	add_child(timer)
	timer.start()


## El headless se va cuando el shim que lo lanzó deja de renovar su .keep o se abre el editor de verdad.
func _check_offline() -> void:
	var keep := editors_dir().path_join("%d.keep" % OS.get_process_id())
	var kept := FileAccess.file_exists(keep) and Time.get_unix_time_from_system() - FileAccess.get_modified_time(keep) <= OFFLINE_KEEP_S
	if kept and not _real_editor_open():
		return
	add(&"mcp", "closing the headless editor: %s" % ("the editor was opened" if kept else "no agent uses it"))
	DirAccess.remove_absolute(keep)
	get_tree().quit()


func _real_editor_open() -> bool:
	var dir := editors_dir()
	for file: String in DirAccess.get_files_at(dir):
		if not file.ends_with(".json"):
			continue
		var entry: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(file)))
		if entry is Dictionary and str(entry.get("project")) == EditorAccess.project_path() and not entry.get("offline", false) \
				and int(entry.get("pid", 0)) != OS.get_process_id() and McpPublication.listening(str(entry.get("url"))):
			return true
	return false


func _write_connection(external: String) -> Error:
	var path := ProjectSettings.globalize_path(CONNECTION_PATH)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.close()
	FileAccess.set_unix_permissions(path, 384)  # 0o600, antes de escribir el token
	file = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify({
		"about": "AnvilMcp, the \"godot\" MCP server of the Godot editor open in this project. How to connect: res://addons/anvil_mcp/CONNECT.md. Valid while the editor is open; the url changes when it restarts, the token doesn't.",
		"project": EditorAccess.project_path(),
		"url": url(),
		"token": external,
		"mcpServers": {SERVER_NAME: {"type": "http", "url": url(), "headers": {"Authorization": "Bearer " + external}}},
		"mcpServersStdio": {SERVER_NAME: stdio_entry()},
		"pid": OS.get_process_id(),
	}, "  "))
	file.close()
	return OK


## El token de una sesión del cliente ("" = la primera, con el token del server).
func token(session: String = "") -> String:
	if not is_listening():
		return ""
	return server.token if session.is_empty() else server.session_token(session)


## La entrada `mcpServers` de ACP para una sesión: HTTP si el agente lo soporta; si no, el shim stdio.
## {} si el server no escucha o el shim no se pudo preparar.
func server_entry(session: String, http: bool) -> Dictionary:
	if not is_listening():
		return {}
	var session_token := token(session)
	if http:
		return server.http_server_entry(session_token)
	return StdioShimInstaller.server_entry(SERVER_NAME, server.url(), session_token)


func remove_session(session: String) -> void:
	if server:
		server.remove_session_token(session)


## Las sesiones que tenían el juego parado en un breakpoint lo sueltan (las rutas que se liberaron).
func release_session(session: String) -> PackedStringArray:
	return await debug_tools.release_session(session) if debug_tools else PackedStringArray()


## Reinicia el server con un token nuevo, en el mismo puerto. OK o el error.
func regenerate_token() -> Error:
	if server == null:
		return ERR_UNAVAILABLE
	var current := server.port() if server.is_listening() else port
	return server.start(current)


func diagnostics_of(caller: String) -> Dictionary:
	return server.diagnostics_of(caller) if server else {}


## Registra tools del cliente (sus proveedores: `tools() -> Array[McpTool]`).
func register_provider(provider: Object, extended: bool = false) -> void:
	if registry:
		registry.register_provider(provider, extended)


func unregister_provider(provider: Object) -> void:
	if registry:
		registry.unregister_provider(provider)


func current_caller() -> String:
	return registry.current_caller if registry else ""


func running_calls() -> int:
	return registry.running_calls if registry else 0


func group_of(tool_name: String) -> String:
	return registry.group_of(tool_name) if registry else ""


func tool_group(tool_name: String, args: Dictionary) -> String:
	return registry.tool_group(tool_name, args) if registry else ""


func write_targets(tool_name: String, args: Dictionary) -> Dictionary:
	return registry.write_targets(tool_name, args) if registry else {"declared": false, "paths": PackedStringArray()}


func catalog() -> Array[Dictionary]:
	return registry.catalog() if registry else ([] as Array[Dictionary])


func reset_loops(caller: String) -> void:
	if registry:
		registry.reset_loops(caller)


## Corre una tool para el usuario, sin permiso (la pide él): el texto del resultado.
func run_for_user(tool_name: String, args: Dictionary) -> String:
	return await registry.run_for_user(tool_name, args) if registry else ""


## Cambia lo de la configuración que se puede cambiar en caliente.
func configure(output_chars: int, image_side: int, compact_tools: bool, tools_dir: String) -> void:
	max_output_chars = output_chars
	max_image_side = image_side
	compact = compact_tools
	project_tools_dir = tools_dir
	if registry:
		registry.max_output_chars = output_chars
		registry.max_image_side = image_side
		registry.compact = compact_tools
	if project_tools:
		project_tools.dir = ProjectToolLoader.resolve_dir(tools_dir)
	if run_tools:
		run_tools.max_image_side = image_side


## Las tools del proyecto sin aprobar en esta máquina, leídas de nuevo: [{name, key, ...}].
func held_project_tools() -> Array:
	if project_tools == null:
		return []
	project_tools.refresh()
	return project_tools.held()


## Deshace el paso de una tool de edición ("" si se pudo; si no, el motivo).
func undo(info: Dictionary) -> String:
	return EditorUndo.undo(info)


## Todo el Output del editor y el juego desde que arrancó AnvilMcp.
func output_text() -> String:
	return errors.output_text() if errors else ""


func verify_changed_scripts(since_unix: int) -> String:
	return await diagnostics.verify_changed_scripts(since_unix) if diagnostics else ""


## El estado del juego: {state: "idle"|"launching"|"started"|"probe_ready"|"breaked"|"stopped", label, age}.
func game_state() -> Dictionary:
	if run_tools == null:
		return {"state": "idle", "label": "", "age": -1}
	var state := str(RunTools.GameRunState.find_key(run_tools.run_state)).to_lower()
	return {"state": state, "label": run_tools.run_state_name(), "age": -1 if state == "idle" else run_tools.run_state_age_seconds()}


## El juego que corre ahora lo lanzó una tool (y no el usuario).
func harness_run() -> bool:
	return run_tools != null and run_tools.harness_run


func any_breaked() -> bool:
	return debugger != null and debugger.any_breaked()


func break_reason() -> String:
	return PlaytestDebugger.break_reason()


## Por qué no se puede capturar el juego ahora: "no_game", "no_probe", "breaked" o "".
func game_unavailable(allow_breaked: bool = true) -> String:
	if not EditorInterface.is_playing_scene():
		return "no_game"
	if run_tools == null or not debugger.has_probe():
		return "no_probe"
	if not allow_breaked and debugger.any_breaked():
		return "breaked"
	return ""


## El frame del juego como Image, o null.
func capture_game() -> Variant:
	return await run_tools.capture_frame() if game_unavailable().is_empty() else null


## El nodo bajo el punto `uv` (0..1) de la captura del juego.
func point_at(uv: Vector2) -> Dictionary:
	var why := game_unavailable(false)
	return {"error": why} if not why.is_empty() else await run_tools.point_at(uv)


func regressions_running() -> bool:
	return run_tools != null and run_tools.regressions_running


func run_saved_regressions(entries: Array[Dictionary], repeat: int) -> Array:
	return await run_tools.run_saved_regressions(entries, repeat) if run_tools else []


# --- internos ---------------------------------------------------------------------------------------

static func external_auto_allowed(mode: String, group: String) -> bool:
	return group in AUTO_ALLOWED or (mode == MODE_AUTO and group in AUTO_MODE_ALLOWED)


func _authorize(caller: String, group: String, title: String, description: String) -> bool:
	# La app aparte (m20-06) autoriza cada llamada con el modo y la tarjeta de su pestaña antes de
	# mandarla; su token no lo ve ningún agente.
	if caller == McpPublication.APP_CALLER:
		return true
	if authorizer.is_valid() and caller != EXTERNAL_CALLER:
		return bool(await authorizer.call(caller, group, title, description))
	var mode := str(external_mode_provider.call()) if external_mode_provider.is_valid() else MODE_ASK
	if external_auto_allowed(mode, group) or (_grants.has(group) and group != ToolGroups.GROUP_RESTART):
		return true
	return await _ask_in_editor(group, title, description)


## Pregunta en el editor (sin un cliente que tenga su propia tarjeta de permiso). Sin respuesta en
## PROMPT_TIMEOUT_S, o si AnvilMcp se apaga mientras tanto, se niega.
func _ask_in_editor(group: String, title: String, description: String) -> bool:
	var dialog := ConfirmationDialog.new()
	dialog.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	dialog.title = I18n.t("AnvilMcp: an agent asks to use an editor tool")
	dialog.dialog_text = "%s\n\n%s" % [title, description.left(PROMPT_TEXT_CHARS)]
	dialog.dialog_autowrap = true
	dialog.ok_button_text = I18n.t("Allow")
	dialog.cancel_button_text = I18n.t("Deny")
	if group != ToolGroups.GROUP_RESTART:
		dialog.add_button(I18n.t("Allow this kind of tool until the editor restarts"), false, "always")
	if group in AUTO_MODE_ALLOWED and external_mode_setter.is_valid():
		dialog.add_button(I18n.t("Switch to Auto (allow edits & run)"), false, "auto")
	var answer := [""]
	dialog.confirmed.connect(func() -> void: answer[0] = "allow")
	dialog.canceled.connect(func() -> void:
		if answer[0].is_empty():
			answer[0] = "deny")
	dialog.custom_action.connect(func(action: StringName) -> void:
		answer[0] = str(action)
		dialog.hide())
	# Sobre la ventana del editor y sin bloquearlo: con el pedido de un agente de afuera, el diálogo
	# puede abrirse mientras el usuario mira otro escritorio, y un modal escondido parece un editor colgado.
	dialog.exclusive = false
	EditorInterface.popup_dialog_centered(dialog, Vector2i(560, 0))
	DisplayServer.window_request_attention(EditorInterface.get_base_control().get_window().get_window_id())
	var deadline := Time.get_ticks_msec() + PROMPT_TIMEOUT_S * 1000
	while answer[0].is_empty() and Time.get_ticks_msec() < deadline and is_inside_tree():
		await get_tree().process_frame
	if is_instance_valid(dialog):
		dialog.queue_free()
	if answer[0] == "always":
		_grants[group] = true
	elif answer[0] == "auto" and external_mode_setter.is_valid():
		external_mode_setter.call(MODE_AUTO)
	return answer[0] in ["allow", "always", "auto"]


func _guard(caller: String, tool_name: String, args: Dictionary) -> String:
	var importing := await _wait_import(tool_name)
	if not importing.is_empty() or not guard.is_valid():
		return importing
	return str(await guard.call(caller, tool_name, group_of(tool_name), args))


## Las tools que escriben esperan a que el editor termine de importar (m14-02): editar mientras
## importa pisa recursos a medio cargar. "" para seguir; si no termina a tiempo, el motivo.
func _wait_import(tool_name: String) -> String:
	if not group_of(tool_name) in [ToolGroups.GROUP_EDIT_SCENE, ToolGroups.GROUP_EDIT_FILES, ToolGroups.GROUP_PROJECT]:
		return ""
	var filesystem := EditorInterface.get_resource_filesystem()
	var deadline := Time.get_ticks_msec() + IMPORT_WAIT_S * 1000
	while filesystem.is_scanning() and Time.get_ticks_msec() < deadline and is_inside_tree():
		await get_tree().process_frame
	if not is_inside_tree():
		return "AnvilMcp stopped while waiting for asset import."
	if filesystem.is_scanning():
		return "EDITOR_IMPORTING: the editor is still importing assets after %d s. Retry godot.%s in a few seconds; editing now could overwrite half-loaded resources." % [IMPORT_WAIT_S, tool_name]
	return ""


func _unsaved_buffer(abs_path: String) -> Variant:
	return unsaved_buffer.call(abs_path) if unsaved_buffer.is_valid() else null


## Lo abierto en el editor, el foco de godot.project_map sin `focus` (m11-26): la escena actual y
## el script del editor de scripts.
func _editor_focus() -> PackedStringArray:
	var focus := PackedStringArray()
	var scene := EditorInterface.get_edited_scene_root()
	if scene and not scene.scene_file_path.is_empty():
		focus.append(scene.scene_file_path)
	var script := EditorInterface.get_script_editor().get_current_script()
	var script_path := MapTools.focus_of_script(script.resource_path) if script else ""
	if not script_path.is_empty() and not script_path in focus:
		focus.append(script_path)
	return focus


func _on_project_tools_changed() -> void:
	if project_tools != null:
		project_tools_changed.emit()


func remove_playtest_autoload() -> void:
	PlaytestAutoload.unregister(_plugin)


func _on_editor_breakpoint_toggled(path: String, line: int, enabled: bool) -> void:
	if debug_tools:
		debug_tools.on_user_breakpoint_toggled(path, line, enabled)


## El EditorDebuggerNode del editor (clase interna, sin API): emite breakpoint_toggled(path, line, enabled)
## cuando el usuario prende o apaga una línea del margen, después de mandarla a los juegos.
static func editor_debugger_node() -> Node:
	var found := EditorInterface.get_base_control().find_children("*", "EditorDebuggerNode", true, false)
	return found[0] if not found.is_empty() and found[0].has_signal(&"breakpoint_toggled") else null
