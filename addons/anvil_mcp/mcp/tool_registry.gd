@tool
extends RefCounted
## Registro de tools `godot.*` (spec §5–6): lista, valida argumentos, aplica la política de
## permisos del lado del server, ejecuta, recorta la salida y lo deja todo en el log (canal mcp).
## Con `compact` (m3-09, D56), tools/list trae solo el núcleo tipado; las demás ("extendidas") se
## descubren con `godot.methods` y se llaman con `godot.run(method, params)`, con su validación y
## su permiso. Llamarlas por su nombre sigue funcionando.

## El agente repite una llamada (o un ciclo de hasta LOOP_MAX_PERIOD) con el mismo resultado
## LOOP_WARN_REPEATS veces seguidas en el turno (m11-79): sale una vez por racha, para el One-shot.
signal tool_loop(caller: String, seen: Dictionary)

const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const UntrustedText := preload("res://addons/forge_anvil_common/mcp/untrusted_text.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")
const EditorAccess := preload("editor_access.gd")
const ToolLoopGuard := preload("tool_loop_guard.gd")

const LOG_SUMMARY_CHARS := 120
## Tools que ya traen en su resultado los errores nuevos: solo avanzan la marca (m14-02).
const REPORTS_ERRORS: PackedStringArray = ["get_errors", "validate_scripts", "run_scene", "game_tree", "game_get", "game_set", "game_call", "game_wait", "game_input", "game_find", "game_ui", "game_ui_act", "game_script", "game_pause", "game_step", "game_watch"]
## Detector de loops de todas las tools (m11-79), por sesión y por turno.
const LOOP_MAX_PERIOD := 3
const LOOP_WARN_REPEATS := 3
const LOOP_WARNING := "Harness: you made the same godot.* call%s (%s) %d times in a row this turn and got the same result every time, so repeating it will not change anything. Stop and try another approach: other arguments, another tool, read the state or the errors first, or tell the user what blocks you."
## Errores que se listan en el aviso; los demás se cuentan.
const NEW_ERRORS_SHOWN := 5
## La marca de un bloque de texto que ya trae sus sobres (ver `sealed`); no sale en el resultado.
const ENVELOPED_BLOCK := "_enveloped"
const METHODS_TOOL := "methods"
const RUN_TOOL := "run"
## Categoría de las tools propias del proyecto (m11-46) en el catálogo.
const PROJECT_CATEGORY := "agent_tools"

## Con `add(channel, message, raw)`: el AgentLog del cliente o el propio AnvilMcp.
var agent_log: Object
## Callable(group: String, title: String, description: String) -> bool (se espera con await).
## Sin authorizer se permite todo (tests).
var authorizer: Callable
## Con varias sesiones abiertas (m7-44): `(caller, group, title, description) -> bool` con la sesión
## que llama ("" la primera). Si es válido, reemplaza a `authorizer`.
var session_authorizer: Callable
## `(caller, tool_name, args) -> String`: "" deja correr la tool; si no, el motivo por el que otra
## sesión la impide (edita ese archivo, tiene el juego). Puede esperar (la cola del juego).
var guard: Callable
## `(caller, tool_name, args) -> String`: un rechazo que no depende del usuario (una sesión en una copia
## aparte no puede usar las tools que editan el editor, m11-09; un mensaje a una sesión con más
## permisos). Corre antes de pedir permiso, para no mostrar una tarjeta que igual se rechazaría.
var precheck: Callable
var _last_precheck: String = ""
## La sesión que llama a la tool en curso, para los handlers que la necesitan (godot.sessions):
## vale al empezar el handler, antes de su primer await, y mientras se arma la descripción de la
## tarjeta de permiso (el describer de restart_editor nombra las otras pestañas, m12-54).
var current_caller: String = ""
## (caller, tool_name, args) -> String: texto del harness que va al final del resultado de una tool que
## salió bien, fuera de los sobres (m11-25: las reglas del proyecto para los archivos que tocó). "" nada.
var result_note: Callable
## Tools del agente corriendo ahora (m11-24: un guardado durante una es del agente, no del usuario).
var running_calls: int = 0
var max_output_chars: int = 20000
var max_image_side: int = 1280
## tools/list solo con el núcleo, más `methods` y `run` para las extendidas.
var compact: bool = false
## Errores nuevos en cada respuesta (m14-02): `() -> int`, la marca actual del ErrorCollector, y
## `(since: int) -> Array[Dictionary]`, sus entradas desde ahí. Sin asignar, no se avisa.
var error_mark: Callable
var errors_since: Callable
var _error_marks: Dictionary = {}  # caller -> marca de la última respuesta
## `(tool_name) -> bool`: tools que ya vigila otro detector ahora (el del playtest, m11-49), para no
## avisar dos veces. Sin asignar, se miran todas.
var loop_exempt: Callable
var _loop_guards: Dictionary = {}  # caller -> ToolLoopGuard del turno en curso

var _tools: Dictionary = {}  # name -> McpTool
var _order: PackedStringArray = []
## Objetos dueños de los handlers: un Callable no mantiene vivo a su RefCounted.
var _providers: Array = []
var _extended: Dictionary = {}  # name -> true
## name -> categoría: el proveedor que la registró («read», «scene_edit», «run»…), para la lista
## de tools de Extensiones (m12-46).
var _categories: Dictionary = {}
## Las tools propias del proyecto (m11-46): un ProjectToolLoader. Se sincronizan antes de cada
## godot.methods, godot.run, catálogo y tools/list, así una tool nueva o editada entra sin reiniciar.
var project_tools: RefCounted
## Lo que se le dice al agente de una tool del proyecto frenada (m13-36): no la puede aprobar él.
const HELD_NOTE := "not approved on this machine yet: ask the user to read its code and approve it in the Godot editor (Project → Tools → AnvilMcp: approve the project's tools)"
var _project_names: PackedStringArray = []


func register(tool: McpTool) -> void:
	if not _tools.has(tool.name):
		_order.append(tool.name)
	_tools[tool.name] = tool
	ToolGroups.godot_tool_names[tool.name] = true


## Registra las tools de un proveedor (objeto con `tools() -> Array`) y lo mantiene vivo.
## `extended`: sus tools no van en tools/list con `compact`.
func register_provider(provider: Object, extended: bool = false) -> void:
	if not provider in _providers:
		_providers.append(provider)
	var category := provider_category(provider)
	for tool: McpTool in provider.call(&"tools"):
		register(tool)
		_categories[tool.name] = category
		if extended:
			_extended[tool.name] = true


## Saca las tools de un proveedor (el de un cliente que se desengancha).
func unregister_provider(provider: Object) -> void:
	if not provider in _providers:
		return
	_providers.erase(provider)
	for tool: McpTool in provider.call(&"tools"):
		_tools.erase(tool.name)
		var index := _order.find(tool.name)
		if index >= 0:
			_order.remove_at(index)
		_categories.erase(tool.name)
		_extended.erase(tool.name)


## «read_tools.gd» → «read», «scene_edit_tools.gd» → «scene_edit»; sin script, «».
static func provider_category(provider: Object) -> String:
	var script := provider.get_script() as Script
	if script == null or script.resource_path.is_empty():
		return ""
	return script.resource_path.get_file().get_basename().trim_suffix("_tools")


## La categoría (el proveedor) de una tool, o «» si no vino de uno.
func category_of(tool_name: String) -> String:
	return str(_categories.get(tool_name, ""))


## Todas las tools para mostrárselas al usuario (m12-46), en orden de registro:
## `{name, category, group, summary, description, extended}`; `summary` es la primera oración.
func catalog() -> Array[Dictionary]:
	sync_project_tools()
	var result: Array[Dictionary] = []
	for tool_name: String in _order:
		var tool: McpTool = _tools[tool_name]
		result.append({"name": tool_name, "category": category_of(tool_name), "group": tool.group, "summary": _first_sentence(tool.description), "description": tool.description, "extended": _extended.has(tool_name)})
	# Las del proyecto que no cargaron (frenadas o con un error) también, para verlas y aprobarlas
	# (m11-46): `state` y, las frenadas, `held` con lo que pide «Aprobar…».
	if project_tools != null:
		var held_items := {}
		for item: Dictionary in project_tools.call(&"held"):
			held_items[item.name] = item
		for entry: Dictionary in project_tools.call(&"entries"):
			if entry.state == "ready":
				continue
			var row := {"name": entry.name, "category": PROJECT_CATEGORY, "group": ToolGroups.GROUP_PROJECT_TOOLS, "summary": entry.error, "description": "%s\n%s" % [entry.path, entry.error], "extended": true, "state": entry.state}
			if held_items.has(entry.name):
				row["held"] = held_items[entry.name]
			result.append(row)
	return result


## Tools sueltas que pasan a extendidas (las de un proveedor que es núcleo en parte).
func mark_extended(tool_names: PackedStringArray) -> void:
	for tool_name: String in tool_names:
		_extended[tool_name] = true


func is_extended(tool_name: String) -> bool:
	return _extended.has(tool_name)


func has_tool(tool_name: String) -> bool:
	return _tools.has(tool_name) or (tool_name in [METHODS_TOOL, RUN_TOOL] and not _extended.is_empty())


func get_tool(tool_name: String) -> McpTool:
	return _tools.get(tool_name)


func names() -> PackedStringArray:
	return _order


## Resultado de tools/list.
func list() -> Array:
	sync_project_tools()
	var result: Array = []
	for tool_name: String in _order:
		if not (compact and _extended.has(tool_name)) and not tool_name in _project_names:
			result.append((_tools[tool_name] as McpTool).to_mcp())
	# Sin la lista compacta, godot.methods/godot.run van igual si hay tools del proyecto: es por donde
	# llegan (m11-46).
	if (compact and not _extended.is_empty()) or not _project_names.is_empty():
		result.append(_methods_tool().to_mcp())
		result.append(_run_tool().to_mcp())
	return result


## Grupos cuyas tools escriben el proyecto: en un modo del proyecto con archivos limitados (m11-39),
## cada una tiene que declarar write_targets o se rechaza.
const WRITE_GROUPS: PackedStringArray = [ToolGroups.GROUP_EDIT_SCENE, ToolGroups.GROUP_EDIT_FILES, ToolGroups.GROUP_PROJECT, ToolGroups.GROUP_ADDONS]


## Las rutas que escribe `tool_name` con `args` (m11-39): `{declared, paths}`. `declared` false si la
## tool escribe (por su grupo) pero no dice dónde: no se puede revisar. Una tool que no escribe y no
## declara nada: declared true, sin rutas.
func write_targets(tool_name: String, args: Dictionary) -> Dictionary:
	var tool: McpTool = _tools.get(tool_name)
	if tool == null:
		return {"declared": false, "paths": PackedStringArray()}
	if tool.write_targets.is_valid():
		var paths: Variant = tool.write_targets.call(args)
		var result: PackedStringArray = []
		for path: Variant in (paths if paths is PackedStringArray or paths is Array else []):
			if path is String and not str(path).is_empty() and not str(path) in result:
				result.append(str(path))
		return {"declared": true, "paths": result}
	return {"declared": not tool.group in WRITE_GROUPS, "paths": PackedStringArray()}


## Lo que hace falta para autorizar una llamada en otro proceso (la app aparte, m20-06): `{group, title,
## description, targets}` (targets como write_targets(), para el modo del proyecto y los locks de la
## pestaña), con godot.run abierto en su método; {} si la tool no existe.
func describe(tool_name: String, args: Dictionary) -> Dictionary:
	if tool_name == METHODS_TOOL and not _tools.has(METHODS_TOOL):
		return {"group": ToolGroups.GROUP_READ, "title": "godot." + METHODS_TOOL, "description": "", "targets": {"declared": true, "paths": []}}
	if tool_name == RUN_TOOL and not _tools.has(RUN_TOOL):
		tool_name = str(args.get("method", ""))
		args = args.get("params") if args.get("params") is Dictionary else {}
	if not _tools.has(tool_name):
		sync_project_tools()
	var tool: McpTool = _tools.get(tool_name)
	if tool == null:
		return {}
	var targets := write_targets(tool_name, args)
	return {"group": tool.group_of(args), "title": "godot.%s" % tool.name, "description": tool.describe(args),
		"targets": {"declared": targets.declared, "paths": Array(targets.paths)}}


## Grupo de permisos de una tool, o "" si no existe.
func group_of(tool_name: String) -> String:
	var tool: McpTool = _tools.get(tool_name)
	return tool.group if tool else ""


## Corre una tool para lo que pide el usuario desde la UI (las menciones @errors, @game… del
## composer, m11-08): sin permiso ni guard, porque no la llama el agente. Devuelve el texto del
## resultado (con el tope de max_output_chars) o "" si no existe.
## El grupo de permisos de `tool_name` con `args` ("" si no existe). Lo usan los hooks (m11-24).
func tool_group(tool_name: String, args: Dictionary) -> String:
	if not _tools.has(tool_name):
		sync_project_tools()
	var tool: McpTool = _tools.get(tool_name)
	return tool.group_of(args) if tool else ""


func run_for_user(tool_name: String, args: Dictionary) -> String:
	var tool: McpTool = _tools.get(tool_name)
	if tool == null or not tool.handler.is_valid():
		return ""
	var invalid := tool.validate(args)
	if not invalid.is_empty():
		return invalid
	var result := _limit(sealed(_normalize(await tool.handler.call(args)), tool))
	var texts: PackedStringArray = []
	for block: Variant in result.content:
		if block is Dictionary and block.get("type") == "text":
			texts.append(str(block.text))
	return "\n".join(texts)


## Ejecuta una tool y devuelve siempre un resultado MCP `{content, isError}`.
func call_tool(tool_name: String, args: Variant, caller: String = "") -> Dictionary:
	var started := Time.get_ticks_msec()
	var result: Dictionary
	if tool_name in [METHODS_TOOL, RUN_TOOL] or not _tools.has(tool_name):
		sync_project_tools()
	var error_mark_before: int = _error_marks.get(caller, error_mark.call()) if error_mark.is_valid() else -1
	if tool_name == METHODS_TOOL and not _tools.has(METHODS_TOOL):
		result = _limit(_methods(args if args is Dictionary else {}))
		_log_call(tool_name, args, result, Time.get_ticks_msec() - started)
		return result
	if tool_name == RUN_TOOL and not _tools.has(RUN_TOOL):
		var invalid_run := _run_tool().validate(args if args is Dictionary else {})
		if not invalid_run.is_empty() or not args is Dictionary:
			result = McpTool.error(invalid_run if not invalid_run.is_empty() else "The arguments must be a JSON object.")
			_log_call(tool_name, args, result, Time.get_ticks_msec() - started)
			return result
		if not _tools.has(str(args.method)):
			result = McpTool.error(_not_loaded(str(args.method), "There is no method '%s'. godot.methods lists them." % args.method))
			_log_call(tool_name, args, result, Time.get_ticks_msec() - started)
			return result
		tool_name = str(args.method)
		args = args.get("params", {}) if args.get("params") != null else {}
	var tool: McpTool = _tools.get(tool_name)
	var note_args: Dictionary = {}
	if tool == null:
		result = McpTool.error("There is no tool '%s'. Available: %s." % [tool_name, ", ".join(_order)])
	elif not (args is Dictionary or args == null):
		result = McpTool.error("The arguments must be a JSON object.")
	else:
		var arguments: Dictionary = args if args is Dictionary else {}
		note_args = arguments
		var invalid := tool.validate(arguments)
		if not invalid.is_empty():
			result = McpTool.error(invalid)
		elif not tool.handler.is_valid():
			result = McpTool.error("The tool godot.%s is not available (the addon was reloaded). Retry in a moment." % tool.name)
		elif not _prechecked(caller, tool.name, arguments).is_empty():
			result = McpTool.error(_last_precheck)
		elif _set_caller(caller) and not await _authorize(tool, arguments, caller):
			result = McpTool.error(
				"Permission denied for godot.%s (group %s) by the current mode or by the user. Do not retry: explain what you wanted to do and ask the user to change the mode if needed." % [tool.name, tool.group_of(arguments)]
			)
		else:
			var blocked: String = await guard.call(caller, tool.name, arguments) if guard.is_valid() else ""
			if blocked.is_empty():
				current_caller = caller
				running_calls += 1
				result = _normalize(await tool.handler.call(arguments))
				running_calls -= 1
			else:
				result = McpTool.error(blocked)
	# Antes de los avisos de errores y de las reglas: lo que cambia solo no cuenta como progreso.
	var seen := _observe_loop(caller, tool.name, note_args, result) if tool != null else {}
	if error_mark.is_valid():
		if not tool_name in REPORTS_ERRORS:
			result = _with_new_errors(result, errors_since.call(error_mark_before))
		_error_marks[caller] = error_mark.call()
	result = _limit(sealed(result, tool))
	if result_note.is_valid() and tool != null and not result.get("isError", false):
		var note := str(result_note.call(caller, tool.name, note_args))
		if not note.is_empty():
			result = result.duplicate()
			result["content"] = (result.get("content", []) as Array) + [{"type": "text", "text": note}]
	if int(seen.get("repeats", 1)) >= LOOP_WARN_REPEATS:
		result = result.duplicate()
		var plural := "s" if int(seen.period) > 1 else ""
		result["content"] = (result.get("content", []) as Array) + [{"type": "text", "text": LOOP_WARNING % [plural, seen.tools, seen.repeats]}]
		if int(seen.repeats) == LOOP_WARN_REPEATS:
			tool_loop.emit(caller, seen)
	_log_call(tool_name, args, result, Time.get_ticks_msec() - started)
	return result


## Anota la llamada en el detector de la sesión; {} si la tool la vigila otro.
func _observe_loop(caller: String, name: String, args: Dictionary, result: Dictionary) -> Dictionary:
	if loop_exempt.is_valid() and bool(loop_exempt.call(name)):
		return {}
	if not _loop_guards.has(caller):
		var guard := ToolLoopGuard.new()
		guard.max_period = LOOP_MAX_PERIOD
		_loop_guards[caller] = guard
	return (_loop_guards[caller] as ToolLoopGuard).observe(name, args, result)


## Empieza de cero el detector de loops de una sesión: al terminar cada turno (repetir lo mismo en
## otro turno, después de que el usuario habló, no es un loop).
func reset_loops(caller: String) -> void:
	_loop_guards.erase(caller)


## El aviso de errores y warnings que aparecieron desde la respuesta anterior a esta sesión: así el
## agente se entera en la misma tool, sin esperar al fin del turno ni llamar a get_errors.
static func _with_new_errors(result: Dictionary, entries: Array) -> Dictionary:
	var found := entries.filter(func(entry: Dictionary) -> bool: return entry.get("kind") == "error")
	var warnings := entries.filter(func(entry: Dictionary) -> bool: return entry.get("kind") == "warning").size()
	if found.is_empty() and warnings == 0:
		return result
	var counts: PackedStringArray = []
	if not found.is_empty():
		counts.append("%d error%s" % [found.size(), "" if found.size() == 1 else "s"])
	if warnings > 0:
		counts.append("%d warning%s" % [warnings, "" if warnings == 1 else "s"])
	var lines: PackedStringArray = ["New in the editor since your previous godot.* call: %s (get_errors shows all of them):" % ", ".join(counts)]
	for entry: Dictionary in found.slice(0, NEW_ERRORS_SHOWN):
		var file := str(entry.get("file", ""))
		var location := ("%s:%d" % [file, int(entry.line)] if int(entry.get("line", 0)) > 0 else file) if not file.is_empty() else str(entry.get("source", ""))
		lines.append("- %s — %s" % [location, UntrustedText.wrap(str(entry.get("message", "")).strip_edges().left(300))])
	if found.size() > NEW_ERRORS_SHOWN:
		lines.append("- … and %d more" % (found.size() - NEW_ERRORS_SHOWN))
	var with_notice := result.duplicate()
	var content: Array = (result.get("content", []) as Array).duplicate()
	content.append({"type": "text", "text": "\n".join(lines), ENVELOPED_BLOCK: true})
	with_notice["content"] = content
	return with_notice


## Vuelve a mirar las tools del proyecto y deja en el registro las cargadas, como extendidas.
func sync_project_tools() -> void:
	if project_tools == null:
		return
	project_tools.call(&"refresh")
	for tool_name: String in _project_names:
		_tools.erase(tool_name)
		_extended.erase(tool_name)
		_categories.erase(tool_name)
		var index := _order.find(tool_name)
		if index >= 0:
			_order.remove_at(index)
	_project_names = []
	for tool: McpTool in project_tools.call(&"tools"):
		if _tools.has(tool.name):
			continue
		register(tool)
		_extended[tool.name] = true
		_categories[tool.name] = PROJECT_CATEGORY
		_project_names.append(tool.name)


## true si `tool_name` lo usa el addon (no una tool del proyecto).
func is_builtin(tool_name: String) -> bool:
	return tool_name in [METHODS_TOOL, RUN_TOOL] or (_tools.has(tool_name) and not tool_name in _project_names)


# --- descubrimiento (m3-09) --------------------------------------------------------------------------

func _methods_tool() -> McpTool:
	return McpTool.create(METHODS_TOOL, "read",
		"Lists the extra godot methods that are not in your tool list (tilemaps, animation, resources, moving files, project settings and input actions, Godot API docs, the running game, script profiling…): one line each. Call them with godot.run. Pass `method` to see its full description and parameters, or `query` to filter.",
		{"method": {"type": "string"}, "query": {"type": "string"}}, [], Callable()) as McpTool


func _run_tool() -> McpTool:
	# Corre cualquier método, también los que escriben: sin readOnlyHint, aunque el permiso sea el del
	# método (m11-47).
	return McpTool.with_hints(McpTool.create(RUN_TOOL, "read",
		"Runs an extra godot method (see godot.methods): `method` is its name and `params` its arguments object. The method's own permissions apply.",
		{"method": {"type": "string"}, "params": {"type": "object"}}, ["method"], Callable()),
		{"readOnlyHint": false, "destructiveHint": true, "idempotentHint": false}) as McpTool


func _methods(args: Dictionary) -> Dictionary:
	var wanted := str(args.get("method", "")) if args.get("method") != null else ""
	if not wanted.is_empty():
		var tool: McpTool = _tools.get(wanted)
		if tool == null:
			return McpTool.error(_not_loaded(wanted, "There is no method '%s'. godot.methods without arguments lists them." % wanted))
		var lines: PackedStringArray = ["%s (permission group %s)" % [tool.name, tool.group], tool.full_description(), "Parameters (JSON schema):", JSON.stringify(tool.input_schema)]
		lines.append("Call: godot.run with {\"method\": \"%s\", \"params\": {…}}." % tool.name)
		return McpTool.text("\n".join(lines))
	var query := (str(args.get("query", "")) if args.get("query") != null else "").to_lower()
	var lines: PackedStringArray = []
	for tool_name: String in _order:
		if not _extended.has(tool_name):
			continue
		var tool: McpTool = _tools[tool_name]
		if not query.is_empty() and not tool_name.contains(query) and not tool.description.to_lower().contains(query):
			continue
		var params: PackedStringArray = []
		var required: Array = tool.input_schema.get("required", [])
		for param: String in (tool.input_schema.get("properties", {}) as Dictionary):
			params.append(param if param in required else param + "?")
		var mark := " [project tool]" if tool_name in _project_names else ""
		lines.append("- %s(%s)%s: %s" % [tool_name, ", ".join(params), mark, _first_sentence(tool.description)])
	for entry: Dictionary in project_tools.call(&"entries") if project_tools != null else []:
		if entry.state == "held" and (query.is_empty() or str(entry.name).contains(query)):
			lines.append("- %s [project tool, %s]" % [entry.name, HELD_NOTE])
	if lines.is_empty():
		return McpTool.text("No method matches '%s'." % query)
	lines.insert(0, "Extra methods (call with godot.run {method, params}; godot.methods {method} shows the details):")
	return McpTool.text("\n".join(lines))


## Por qué no está una tool del proyecto que no cargó (frenada o con error); si no es del proyecto, `fallback`.
func _not_loaded(tool_name: String, fallback: String) -> String:
	for entry: Dictionary in project_tools.call(&"entries") if project_tools != null else []:
		if entry.name == tool_name and entry.state == "held":
			return "'%s' is a project tool %s." % [tool_name, HELD_NOTE]
		if entry.name == tool_name and entry.state == "error":
			return "The project tool '%s' (%s) didn't load: %s" % [tool_name, entry.path, entry.error]
	return fallback


static func _first_sentence(text: String) -> String:
	var end := text.find(". ")
	return text.left(end + 1) if end >= 0 else text


## El rechazo del precheck ("" si deja seguir), una sola llamada por tool call: lo deja en _last_precheck.
## Siempre true: para fijar current_caller dentro de la cadena de elif, antes de la tarjeta.
func _set_caller(caller: String) -> bool:
	current_caller = caller
	return true


func _prechecked(caller: String, tool_name: String, args: Dictionary) -> String:
	_last_precheck = str(precheck.call(caller, tool_name, args)) if precheck.is_valid() else ""
	return _last_precheck


func _authorize(tool: McpTool, args: Dictionary, caller: String = "") -> bool:
	var allowed: Variant = true
	var group := tool.group_of(args)
	if session_authorizer.is_valid():
		allowed = await session_authorizer.call(caller, group, "godot.%s" % tool.name, tool.describe(args))
	elif authorizer.is_valid():
		allowed = await authorizer.call(group, "godot.%s" % tool.name, tool.describe(args))
	return allowed == true


## Lo que devolvió el handler → resultado MCP. null (error de script en el handler) → error.
func _normalize(value: Variant) -> Dictionary:
	if value is Dictionary and value.get("content") is Array:
		var result: Dictionary = value
		if not result.has("isError"):
			result["isError"] = false
		return result
	if value is String:
		return McpTool.text(value)
	if value is Image:
		return McpTool.image(value)
	return McpTool.error("The tool failed without a result (internal harness error). Check the editor's Output panel.")


## Los sobres de un resultado (m11-45): con ENVELOPE_ALL envuelve el texto de un resultado bueno, y
## pone un nonce nuevo, el de esta llamada, en todos los sobres que trae.
static func sealed(result: Dictionary, tool: McpTool) -> Dictionary:
	var wrap_all: bool = tool != null and tool.envelope == McpTool.ENVELOPE_ALL and not result.get("isError", false)
	var nonce := UntrustedText.new_nonce()
	var content: Array = []
	for block: Variant in result.get("content", []):
		if block is Dictionary and block.get("type") == "text":
			var text := str(block.get("text", ""))
			var item: Dictionary = (block as Dictionary).duplicate()
			# Un bloque que el harness marcó con sus sobres ya puestos (el aviso de errores nuevos) queda
			# como está. La marca es del bloque y no del texto: un texto que trae el marcador del nonce
			# igual va en un sobre, y `wrap` le borra el marcador.
			var whole: bool = wrap_all and not item.get(ENVELOPED_BLOCK, false)
			item.erase(ENVELOPED_BLOCK)
			item["text"] = UntrustedText.seal(UntrustedText.wrap(text) if whole else text, nonce)
			content.append(item)
		else:
			content.append(block)
	var out := result.duplicate()
	out["content"] = content
	return out


## Recorta el texto total a `max_output_chars` y reescala imágenes a `max_image_side`.
func _limit(result: Dictionary) -> Dictionary:
	var remaining := max_output_chars
	var content: Array = []
	for block: Variant in result.get("content", []):
		if not block is Dictionary:
			continue
		var item: Dictionary = block
		match str(item.get("type", "")):
			"text":
				var text := str(item.get("text", ""))
				if text.length() > remaining:
					var cut := maxi(remaining, 0)
					text = UntrustedText.close_cut(text.left(cut)) + "\n…[output truncated: %d of %d characters. Request less (depth, path, pattern) to see the rest]" % [cut, text.length()]
				remaining -= text.length()
				content.append({"type": "text", "text": text})
			"image":
				content.append(_limit_image(item))
			_:
				content.append(item)
	result["content"] = content
	return result


func _limit_image(block: Dictionary) -> Dictionary:
	var bytes := Marshalls.base64_to_raw(str(block.get("data", "")))
	var image := Image.new()
	if str(block.get("mimeType", "")) != "image/png" or image.load_png_from_buffer(bytes) != OK:
		return block
	if maxi(image.get_width(), image.get_height()) <= max_image_side:
		return block
	image = EditorAccess.fit_image(image, max_image_side)
	return {"type": "image", "mimeType": "image/png", "data": Marshalls.raw_to_base64(image.save_png_to_buffer())}


func _log_call(tool_name: String, args: Variant, result: Dictionary, msec: int) -> void:
	if agent_log == null:
		return
	var summary := ""
	var raw_content: Array = []
	for block: Dictionary in result.get("content", []):
		if block.get("type") == "image":
			raw_content.append({"type": "image", "mimeType": block.get("mimeType"), "bytes": str(block.get("data", "")).length() * 3 / 4})
			if summary.is_empty():
				summary = "[image]"
			continue
		raw_content.append(block)
		if block.get("type") == "text" and summary.is_empty():
			summary = str(block.text).replace("\n", " ").left(LOG_SUMMARY_CHARS)
	var status := "error" if result.get("isError", false) else "ok"
	var tool: McpTool = _tools.get(tool_name)
	var call_text := tool.describe(args) if tool and args is Dictionary else ""
	agent_log.add(AgentLog.CH_MCP, "godot.%s(%s) · %d ms · %s: %s" % [tool_name, call_text, msec, status, summary], JSON.stringify({"arguments": args, "isError": result.get("isError", false), "content": raw_content}))
