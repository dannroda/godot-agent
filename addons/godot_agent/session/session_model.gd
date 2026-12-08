@tool
extends RefCounted
## Fuente de verdad de la sesión: entradas (con merge de chunks), tool calls por id, plan, modos,
## opciones de configuración, comandos, uso de tokens y estado. Emite señales granulares.
## No hace IO: el SessionController le aplica lo que llega por ACP.

signal state_changed(state: SessionState)
## set_state aplicó un cambio que no está en SESSION_STATE_TRANSITIONS (m13-13). El controller lo
## anota en el Agent Log; sin nadie conectado, se avisa con push_warning.
signal unexpected_transition(from: SessionState, to: SessionState)
signal entry_added(entry: ChatEntry)
signal entry_updated(entry: ChatEntry)
signal entry_removed(entry: ChatEntry)
signal entries_cleared
signal tool_call_changed(call: ToolCall, group: ChatEntry)
signal plan_changed(plan: Array)
signal usage_changed(used: int, size: int)
signal agent_modes_changed(current_id: String, modes: Array)
signal config_options_changed(options: Array)
signal commands_changed(commands: Array)
signal title_changed(title: String)
signal harness_mode_changed(mode: HarnessMode)
## Cambió el modo del proyecto (m11-39): `mode` es el modo leído de su .json, o {} sin modo del proyecto.
signal project_mode_changed(mode: Dictionary)
## El modo del proyecto negó o rechazó algo (m11-39): `what` es lo que se pidió; el informe del One-shot
## lo lista con el motivo.
signal project_mode_denied(what: String, mode_name: String)
## Remote Control de Claude Code (m7-21): link de la sesión en claude.ai, o "" si está apagado.
signal remote_control_changed(url: String)
## La cuenta del agente cambió (ver `account`).
signal account_changed
signal turn_finished(stop_reason: String)
## Una compactación de la conversación (compaction_update, m11-60) cambió de estado: `entry` es su
## fila en el chat. `status`: in_progress, completed, cancelled o failed.
signal compaction_changed(entry: ChatEntry, status: String)
signal permission_requested(request: PermissionRequest)
signal elicitation_requested(request: ElicitationRequest)
## Se soltaron las `count` entradas más viejas para no tener la sesión entera en memoria (m7-55).
signal entries_dropped(count: int)
## Entradas anteriores leídas del historial («Mostrar anteriores», m7-55): quedaron al principio.
signal entries_prepended(entries: Array[ChatEntry])

const ChatEntry := preload("chat_entry.gd")
const ToolCall := preload("tool_call.gd")
const PermissionRequest := preload("permission_request.gd")
const ElicitationRequest := preload("elicitation_request.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const ModeModels := preload("../core/mode_models.gd")

enum SessionState {
	DISCONNECTED,  ## sin proceso
	STARTING,  ## proceso lanzado, initialize / session/new en curso
	READY,  ## sesión abierta, esperando un prompt
	PROMPTING,  ## turno en curso
	CANCELLING,  ## session/cancel enviado, esperando el stopReason
	FAILED,  ## el agente no arrancó o se cayó
	LOGIN_REQUIRED,  ## la sesión no abrió porque el agente pide iniciar sesión (m12-11): no es un error. Al final para no cambiar los valores.
}

## Transiciones esperadas entre estados (m13-13). Una que no está acá se aplica igual, pero se
## anota (`unexpected_transition`): el estado es la fuente de verdad, la tabla documenta los caminos.
## - DISCONNECTED → STARTING: start(). FAILED y LOGIN_REQUIRED no vuelven a DISCONNECTED con stop():
##   la tarjeta con la causa y sus acciones se queda a la vista.
## - STARTING: session/new o session/load terminan en READY, en FAILED (error, el proceso no arrancó
##   o se cayó) o en LOGIN_REQUIRED (session/new pide autenticarse); stop() lo corta a DISCONNECTED.
## - READY → PROMPTING (un turno), STARTING (nueva sesión en el mismo proceso), DISCONNECTED (stop)
##   o FAILED (el proceso se cayó esperando).
## - PROMPTING → READY (fin del turno), CANCELLING (session/cancel); DISCONNECTED y FAILED como READY.
## - CANCELLING → READY cuando el agente confirma (o vence el plazo); DISCONNECTED y FAILED como READY.
## - FAILED / LOGIN_REQUIRED → STARTING: reintentar, o volver a abrir la sesión después del login.
## - LOGIN_REQUIRED → FAILED: el proceso del agente sigue vivo esperando el login y se cae solo.
## Cómo se llama cada estado para el usuario (tooltip del encabezado, m13-29).
const SESSION_STATE_LABELS: Dictionary = {
	SessionState.DISCONNECTED: "not started",  # i18n
	SessionState.STARTING: "connecting",  # i18n
	SessionState.READY: "ready",  # i18n
	SessionState.PROMPTING: "working",  # i18n
	SessionState.CANCELLING: "cancelling",  # i18n
	SessionState.FAILED: "error",  # i18n
	SessionState.LOGIN_REQUIRED: "sign-in needed",  # i18n
}

const SESSION_STATE_TRANSITIONS: Dictionary = {
	SessionState.DISCONNECTED: [SessionState.STARTING],
	SessionState.STARTING: [SessionState.READY, SessionState.FAILED, SessionState.LOGIN_REQUIRED, SessionState.DISCONNECTED],
	SessionState.READY: [SessionState.PROMPTING, SessionState.STARTING, SessionState.DISCONNECTED, SessionState.FAILED],
	SessionState.PROMPTING: [SessionState.READY, SessionState.CANCELLING, SessionState.DISCONNECTED, SessionState.FAILED],
	SessionState.CANCELLING: [SessionState.READY, SessionState.DISCONNECTED, SessionState.FAILED],
	SessionState.FAILED: [SessionState.STARTING],
	SessionState.LOGIN_REQUIRED: [SessionState.STARTING, SessionState.FAILED],
}

## Modos del harness (spec §7). Viven del lado del cliente.
## AUTO va al final para no cambiar los valores de los demás (D57); en la UI se muestra después de BUILD.
## PLAN va al final (m11-70): los modos se guardan como int, y agregarlo en el medio los correría.
enum HarnessMode { ASK, REVIEW, BUILD, ONESHOT, AUTO, PLAN }

## El modo base de un modo del proyecto (su campo `base`).
const BASE_MODES: Dictionary = {"ask": HarnessMode.ASK, "review": HarnessMode.REVIEW, "build": HarnessMode.BUILD, "auto": HarnessMode.AUTO}

const HARNESS_MODE_LABELS: Dictionary = {
	HarnessMode.ASK: "Ask",  # i18n
	HarnessMode.PLAN: "Plan",  # i18n  (el selector sigue este orden: Plan después de Preguntar)
	HarnessMode.REVIEW: "Review",  # i18n
	HarnessMode.BUILD: "Build",  # i18n
	HarnessMode.AUTO: "Auto",  # i18n
	HarnessMode.ONESHOT: "One-shot",  # i18n
}

var state: SessionState = SessionState.DISCONNECTED
## Cuándo cambió `state` por última vez (ticks), para decir hace cuánto está así (m13-29).
var _state_since_ms: int = Time.get_ticks_msec()  # desde que existe el modelo, no desde que abrió el editor
var session_id: String = ""
var title: String = ""
var harness_mode: HarnessMode = HarnessMode.BUILD
## El modo del proyecto elegido (m11-39), como se leyó al elegirlo, o {}. Es una capa sobre
## `harness_mode` (su base): resta archivos y shell y suma instrucciones. Sigue puesto si el harness
## cambia el base (aprobar un plan pasa a Construir): sacar la capa daría más permisos. Lo saca el
## usuario eligiendo un modo fijo.
var project_mode: Dictionary = {}
var remote_control_url: String = ""
var agent_info: Dictionary = {}
## Con qué cuenta está logueado el agente (Claude Code): `{email, org, plan, method}`, o {} si no se
## sabe. Es del proceso, no de la conversación: reset() no la borra.
var account: Dictionary = {}
var agent_capabilities: Dictionary = {}
var auth_methods: Array = []
## El agente acepta `_session/steering` (m11-75): un mensaje que entra en el turno que corre, sin
## cortarlo, como en Claude Code. Lo anuncia en `initialize` (`_meta.steering.supported`).
var steering_supported: bool = false
var current_agent_mode: String = ""
var agent_modes: Array = []
var config_options: Array = []
var commands: Array = []
var plan: Array = []
var usage_used: int = 0
var usage_size: int = 0
## Costo acumulado de la sesión que informa el agente en usage_update (`cost`), o -1 si no lo manda
## (con suscripción suele no mandarlo; no se estima).
var cost_amount: float = -1.0
var cost_currency: String = ""
var last_stop_reason: String = ""
## Mensaje del último error de conexión (estado FAILED).
var failure_message: String = ""
## Por qué falló la sesión o el último turno, de una lista cerrada (DiagnosticReport.FAILURE_KINDS, m11-80):
## "none" mientras nada falló. `failure_code` es el código JSON-RPC de ese error (0 si no hubo).
var failure_kind: String = "none"
## La versión del protocolo ACP que respondió el agente en initialize (0 antes).
var protocol_version: int = 0
var failure_code: int = 0
## true mientras se vuelve a armar una conversación del historial: las señales no son eventos nuevos
## (nada de sincronizar archivos, checkpoints ni playtests).
var replaying: bool = false
## Filas de las compactaciones por compactionId (m11-60).
var _compactions: Dictionary = {}

var pending_permissions: Array[PermissionRequest] = []
var pending_elicitations: Array[ElicitationRequest] = []

var _entries: Array[ChatEntry] = []
var _tool_calls: Dictionary = {}  # toolCallId -> ToolCall
## Tool calls que son la pregunta de una tarjeta de elicitation (AskUserQuestion): no van en el
## grupo de herramientas, la tarjeta ya los muestra (m12-40).
var _question_calls: Dictionary = {}  # toolCallId -> true
var _group_of_call: Dictionary = {}  # toolCallId -> ChatEntry (TOOL_GROUP)
## Subagentes nativos de ACP (m7-43): sesión del hijo -> {state, title, description, launch}, con
## `launch` el tool call de Agent/Task que lo lanzó (lo dice el session_message de su prompt).
var _subagent_sessions: Dictionary = {}
## Salida de cada terminal ACP (m11-15): terminalId -> {output: String, exit_code: Variant}.
var _terminal_outputs: Dictionary = {}
var _plan_entry: ChatEntry
var _next_entry_id: int = 1
## Ventana de la conversación (m7-55): el modelo tiene las entradas desde el evento `first_event` del
## historial; lo anterior se vuelve a leer del archivo (has_older). `event_cursor`: el índice del evento
## que se está aplicando, para la entrada que cree (-1 si no viene del historial).
var first_event: int = 0
var event_cursor: int = -1
## Entradas soltadas menos las que volvieron (puede ser negativo): entry_mark no cambia al soltar.
var _dropped: int = 0


func entries() -> Array[ChatEntry]:
	return _entries


## Marca de «desde acá» que no se corre cuando se sueltan entradas viejas: guardala en lugar de
## entries().size() y pasala a entry_index para recorrer las entradas desde ese punto (m7-55).
func entry_mark() -> int:
	return _dropped + _entries.size()


## Índice en entries() de una marca de entry_mark (0 si esas entradas ya se soltaron).
func entry_index(mark: int) -> int:
	return clampi(mark - _dropped, 0, _entries.size())


## Hay conversación anterior en el historial que no está en memoria.
func has_older() -> bool:
	return first_event > 0


## Suelta hasta `count` entradas del principio, cortando al comienzo de un turno (un mensaje del usuario
## que viene del historial), así lo soltado se puede volver a leer entero. No suelta tarjetas pendientes
## ni el plan. Devuelve cuántas soltó.
func drop_front(count: int) -> int:
	var cut := -1
	for i in range(1, mini(count, _entries.size() - 1) + 1):
		var previous := _entries[i - 1]
		if previous == _plan_entry or (previous.permission and previous.permission.call(&"is_pending")) or (previous.elicitation and previous.elicitation.call(&"is_pending")):
			break
		var entry := _entries[i]
		if entry.kind == ChatEntry.EntryKind.USER and entry.event_index >= 0:
			cut = i
	if cut <= 0:
		return 0
	for i in cut:
		_forget(_entries[i])
	_entries = _entries.slice(cut)
	_dropped += cut
	first_event = _entries[0].event_index
	entries_dropped.emit(cut)
	return cut


func _forget(entry: ChatEntry) -> void:
	var pending: Array = Array(entry.tool_call_ids)
	while not pending.is_empty():
		var id: String = pending.pop_back()
		var call: ToolCall = _tool_calls.get(id)
		if call:
			pending.append_array(call.child_ids)
		_tool_calls.erase(id)
		_group_of_call.erase(id)
		_question_calls.erase(id)
	for id: Variant in _compactions.keys():
		if _compactions[id] == entry:
			_compactions.erase(id)


## Pone al principio la conversación de `older` (un modelo armado con SessionHistory.replay de la parte
## anterior del historial). Sus entradas toman ids nuevos.
func prepend(older: RefCounted) -> void:
	var added: Array[ChatEntry] = []
	var older_entries: Array[ChatEntry] = older.get(&"_entries")
	var older_calls: Dictionary = older.get(&"_tool_calls")
	var older_groups: Dictionary = older.get(&"_group_of_call")
	for entry: ChatEntry in older_entries:
		entry.id = _next_entry_id
		_next_entry_id += 1
		added.append(entry)
	for id: String in older_calls:
		if not _tool_calls.has(id):
			_tool_calls[id] = older_calls[id]
	for id: String in older_groups:
		if not _group_of_call.has(id):
			_group_of_call[id] = older_groups[id]
	_question_calls.merge(older.get(&"_question_calls"))
	_entries = added + _entries
	_dropped -= added.size()
	first_event = int(older.get(&"first_event"))
	entries_prepended.emit(added)


## Un modelo de solo lectura con la conversación de `older` antes que la de este, para recorrerla entera
## (el export) sin tocar el de la sesión.
func joined_after(older: RefCounted) -> RefCounted:
	var result: RefCounted = get_script().new()
	var older_entries: Array[ChatEntry] = older.get(&"_entries")
	var calls: Dictionary = (older.get(&"_tool_calls") as Dictionary).duplicate()
	calls.merge(_tool_calls, true)
	result.set(&"title", title)
	result.set(&"session_id", session_id)
	result.set(&"_entries", older_entries + _entries)
	result.set(&"_tool_calls", calls)
	return result


## El harness escribió `path` por fs/write_text_file (m18-04): la edición sin terminar más reciente que
## lo toca queda marcada como aplicada, y un «failed» posterior del agente no la muestra fallida.
## Devuelve esa llamada, o null.
func mark_write_applied(path: String) -> ToolCall:
	var ids := _tool_calls.keys()
	ids.reverse()
	var target := path.simplify_path()
	for id: Variant in ids:
		var call: ToolCall = _tool_calls[id]
		if call.is_finished() or not call.write_applied.is_empty():
			continue
		for touched: String in call.touched_paths():
			if touched.simplify_path() == target:
				call.write_applied = target
				_emit_tool_call_changed(call)
				return call
	return null


func tool_call(id: String) -> ToolCall:
	return _tool_calls.get(id)


## El tool call godot.* más reciente con ese nombre y esos argumentos que todavía no tiene paso de
## undo asociado (para unir la acción del server MCP con el tool call que ve el agente).
## `redact` (m13-28): los tool calls del modelo llegaron redactados (AcpClient) y el server MCP del
## harness recibe los args reales; con AgentLog.redact_data se comparan los dos redactados.
func find_godot_tool_call(tool_name: String, args: Dictionary, redact: Callable = Callable()) -> ToolCall:
	var found: ToolCall = null
	var compared: Variant = redact.call(args) if redact.is_valid() else args
	for id: String in _tool_calls:
		var call: ToolCall = _tool_calls[id]
		if call.godot_tool_name() == tool_name and call.undo_info.is_empty() and call.godot_arguments() is Dictionary and call.godot_arguments() == compared:
			found = call
	return found


## Avisa a la UI que cambió algo local de un tool call (p. ej. su paso de undo).
func touch_tool_call(call: ToolCall) -> void:
	_emit_tool_call_changed(call)


func is_busy() -> bool:
	return state in [SessionState.PROMPTING, SessionState.CANCELLING]


## Único lugar que cambia `state`. Un cambio fuera de SESSION_STATE_TRANSITIONS se aplica igual y se
## anota: no cambia el comportamiento, deja rastro de un camino que la tabla no contempla.
func set_state(value: SessionState) -> void:
	if state == value:
		return
	var previous := state
	if not value in SESSION_STATE_TRANSITIONS.get(previous, []):
		if unexpected_transition.get_connections().is_empty():
			push_warning("session: unexpected transition %s -> %s" % [state_name(previous), state_name(value)])
		else:
			unexpected_transition.emit(previous, value)
	state = value
	_state_since_ms = Time.get_ticks_msec()
	state_changed.emit(state)


## Segundos desde el último cambio de estado (desde que existe el modelo, si no cambió).
func state_age_seconds() -> int:
	return (Time.get_ticks_msec() - _state_since_ms) / 1000


## El estado de la sesión para el agente, como describe_run_state(): «session: ready (12 s)».
func describe_state() -> String:
	return "session: %s (%d s)" % [SESSION_STATE_LABELS[state], state_age_seconds()]


## true si la sesión no quedó abierta y el chat muestra por qué (el error, o el pedido de login).
func has_failed() -> bool:
	return state in [SessionState.FAILED, SessionState.LOGIN_REQUIRED]


## Nombre del estado tal como está en el enum ("READY"), para el log.
static func state_name(value: SessionState) -> String:
	return str(SessionState.find_key(value))


func set_remote_control(url: String) -> void:
	if url == remote_control_url:
		return
	remote_control_url = url
	remote_control_changed.emit(url)


func set_account(value: Dictionary) -> void:
	if value != account:
		account = value
		account_changed.emit()


## true si el agente publica el comando `/remote-control` (claude-agent-acp con un SDK que lo soporta).
func supports_remote_control() -> bool:
	return commands.any(func(command: Variant) -> bool: return command is Dictionary and command.get("name") == "remote-control")


func set_harness_mode(value: HarnessMode) -> void:
	if harness_mode == value:
		return
	harness_mode = value
	harness_mode_changed.emit(value)


## Elige un modo del proyecto (m11-39): pasa al base y pone la capa. {} la saca (el base queda).
## `keep_base`: solo la capa, sin tocar el modo (el constructor del One-shot sigue en One-shot).
func set_project_mode(mode: Dictionary, keep_base: bool = false) -> void:
	if keep_base:
		if project_mode != mode:
			project_mode = mode
			project_mode_changed.emit(mode)
		return
	if not mode.is_empty():
		var base: int = BASE_MODES.get(str(mode.get("base", "")), HarnessMode.ASK)
		if project_mode == mode and harness_mode == base:
			return
		project_mode = mode
		set_harness_mode(base as HarnessMode)  # quien escuche el base ya ve la capa puesta
		project_mode_changed.emit(mode)
		return
	if project_mode.is_empty():
		return
	project_mode = {}
	project_mode_changed.emit(project_mode)


## El nombre del modo para mostrar: «Diseño de niveles (Construir)» con modo del proyecto, si no el del
## modo fijo. Traducido.
func mode_display() -> String:
	var base := I18n.t(HARNESS_MODE_LABELS[harness_mode])
	return "%s (%s)" % [project_mode.name, base] if not project_mode.is_empty() else base


## «$0.58» o «0.58 EUR»; "" si `amount` es negativo (sin dato).
static func format_cost(amount: float, currency: String) -> String:
	if amount < 0.0:
		return ""
	if currency.is_empty() or currency.to_upper() == "USD":
		return "$%.2f" % amount
	return "%.2f %s" % [amount, currency]


## Limpia la conversación (nueva sesión). Conserva el modo del harness.
func reset() -> void:
	session_id = ""
	title = ""
	plan = []
	commands = []
	usage_used = 0
	usage_size = 0
	cost_amount = -1.0
	cost_currency = ""
	last_stop_reason = ""
	_entries.clear()
	_tool_calls.clear()
	_question_calls.clear()
	_group_of_call.clear()
	_subagent_sessions.clear()
	_terminal_outputs.clear()
	_plan_entry = null
	_compactions.clear()
	first_event = 0
	event_cursor = -1
	_dropped = 0
	cancel_pending_permissions()
	set_remote_control("")
	entries_cleared.emit()
	title_changed.emit(title)
	plan_changed.emit(plan)
	commands_changed.emit(commands)
	usage_changed.emit(usage_used, usage_size)


## Resultado de `initialize`.
func apply_initialize(result: Dictionary) -> void:
	agent_info = result.get("agentInfo", {}) if result.get("agentInfo") is Dictionary else {}
	protocol_version = int(result.get("protocolVersion", 0)) if result.get("protocolVersion") is float or result.get("protocolVersion") is int else 0
	agent_capabilities = result.get("agentCapabilities", {}) if result.get("agentCapabilities") is Dictionary else {}
	auth_methods = result.get("authMethods", []) if result.get("authMethods") is Array else []
	var meta: Variant = result.get("_meta")
	var steering: Variant = meta.get("steering") if meta is Dictionary else null
	steering_supported = steering is Dictionary and steering.get("supported") is bool and steering.get("supported")


## Resultado de `session/new` (o `session/load`).
func apply_session(new_session_id: String, result: Dictionary) -> void:
	session_id = new_session_id
	if result.get("modes") is Dictionary:
		_apply_modes(result.modes.get("currentModeId", ""), result.modes.get("availableModes", []))
	elif not agent_modes.is_empty() or not current_agent_mode.is_empty():
		# Un agente sin modos después de otro que los tenía (otro perfil en la misma pestaña): no le
		# quedan los del anterior, que el harness le pediría con set_mode (m11-58).
		_apply_modes("", [])
	if result.get("configOptions") is Array:
		config_options = result.configOptions
		config_options_changed.emit(config_options)


func supports_image() -> bool:
	var prompt_caps: Variant = agent_capabilities.get("promptCapabilities")
	return prompt_caps is Dictionary and bool(prompt_caps.get("image", false))


func supports_embedded_context() -> bool:
	var prompt_caps: Variant = agent_capabilities.get("promptCapabilities")
	return prompt_caps is Dictionary and bool(prompt_caps.get("embeddedContext", false))


func supports_http_mcp() -> bool:
	var mcp_caps: Variant = agent_capabilities.get("mcpCapabilities")
	return mcp_caps is Dictionary and bool(mcp_caps.get("http", false))


## ACP `logout` (agentCapabilities.auth.logout): Claude Code y Antigravity lo anuncian.
func supports_logout() -> bool:
	var auth: Variant = agent_capabilities.get("auth")
	return auth is Dictionary and auth.get("logout") is Dictionary


func supports_load_session() -> bool:
	return bool(agent_capabilities.get("loadSession", false))


func supports_list_sessions() -> bool:
	var caps: Variant = agent_capabilities.get("sessionCapabilities")
	return caps is Dictionary and caps.get("list") is Dictionary


func supports_resume_session() -> bool:
	var caps: Variant = agent_capabilities.get("sessionCapabilities")
	return caps is Dictionary and caps.get("resume") is Dictionary


func supports_close_session() -> bool:
	var caps: Variant = agent_capabilities.get("sessionCapabilities")
	return caps is Dictionary and caps.get("close") is Dictionary


func supports_delete_session() -> bool:
	var caps: Variant = agent_capabilities.get("sessionCapabilities")
	return caps is Dictionary and caps.get("delete") is Dictionary


func can_resume_sessions() -> bool:
	return supports_load_session() or supports_resume_session()


## Opción de configuración por id (`model`, `mode`…) o {}.
func config_option(id: String) -> Dictionary:
	for option: Variant in config_options:
		if option is Dictionary and option.get("id") == id:
			return option
	return {}


## La opción del modelo: la de category "model" o la de id "model" ({} si el agente no deja elegir).
func model_option() -> Dictionary:
	return ModeModels.model_option(config_options)


func set_config_value(id: String, value: String) -> void:
	for option: Variant in config_options:
		if option is Dictionary and option.get("id") == id:
			option["currentValue"] = value
	config_options_changed.emit(config_options)


# --- entradas ------------------------------------------------------------------------------------

## `harness_label`: el prompt lo armó el harness (ver HarnessPrompts); el chat lo muestra plegado.
func add_user_message(text: String, attachments: Array[Dictionary] = [], harness_label: String = "") -> ChatEntry:
	var entry := _new_entry(ChatEntry.EntryKind.USER)
	entry.text = text
	entry.attachments = attachments
	entry.harness_label = harness_label
	return _push(entry)


## Lo que le llegó al agente por fuera del chat (m12-61, ver ChatEntry.incoming).
func add_incoming(text: String, incoming: Dictionary) -> ChatEntry:
	var entry := _new_entry(ChatEntry.EntryKind.USER)
	entry.text = text
	entry.incoming = incoming
	return _push(entry)


func add_notice(text: String, level: ChatEntry.NoticeLevel = ChatEntry.NoticeLevel.INFO, actions: Array[Dictionary] = []) -> ChatEntry:
	var entry := _new_entry(ChatEntry.EntryKind.NOTICE)
	entry.text = text
	entry.level = level
	entry.actions = actions
	return _push(entry)


## compaction_update (m11-60): una fila por compactionId que cambia con el estado, entre los mensajes
## donde llegó. claude-agent-acp manda el completed dos veces (la segunda sin summary): el resumen
## que ya está no se borra.
func _apply_compaction(update: Dictionary) -> void:
	var id := str(update.get("compactionId", ""))
	var status := str(update.get("status", "completed"))
	var entry: ChatEntry = _compactions.get(id)
	var created := entry == null
	if created:
		entry = _new_entry(ChatEntry.EntryKind.NOTICE)
		if not id.is_empty():
			_compactions[id] = entry
	entry.level = ChatEntry.NoticeLevel.INFO
	match status:
		"in_progress":
			entry.text = I18n.t("Compacting the conversation…")
		"failed":
			entry.text = I18n.t("The agent couldn't compact the conversation.")
			entry.level = ChatEntry.NoticeLevel.WARNING
		"cancelled":
			entry.text = I18n.t("Compaction cancelled.")
		_:
			entry.text = I18n.t("Conversation compacted: from here on the agent works with a summary and may forget details.")
	var summary := compaction_summary(update.get("summary"))
	if not summary.is_empty():
		entry.details_title = I18n.t("Summary the agent kept")
		entry.details = summary
	if created:
		_push(entry)
	else:
		notify_entry_changed(entry)
	compaction_changed.emit(entry, status)


## El texto del `summary` de un compaction_update: bloques de contenido (solo los de texto).
static func compaction_summary(summary: Variant) -> String:
	if summary is String:
		return summary.strip_edges()
	var parts: PackedStringArray = []
	if summary is Array:
		for block: Variant in summary:
			if block is Dictionary and block.get("type") == "text" and block.get("text") is String:
				parts.append(block.text)
	return "\n\n".join(parts).strip_edges()


## Agrega una entrada ya armada (p. ej. una tarjeta de permiso, M2).
func add_entry(entry: ChatEntry) -> ChatEntry:
	entry.id = _next_entry_id
	_next_entry_id += 1
	if entry.created_unix == 0.0:
		entry.created_unix = Time.get_unix_time_from_system()
	return _push(entry)


## Agrega una tarjeta de permiso. Se actualiza sola cuando el pedido se resuelve.
func add_permission(request: PermissionRequest) -> ChatEntry:
	var entry := _new_entry(ChatEntry.EntryKind.PERMISSION)
	entry.permission = request
	entry.text = request.title
	pending_permissions.append(request)
	request.resolved.connect(_on_request_resolved.bind(entry.id), CONNECT_ONE_SHOT)
	_push(entry)
	permission_requested.emit(request)
	return entry


## Agrega una tarjeta de formulario o enlace del agente (`elicitation/create`, m11-17).
func add_elicitation(request: ElicitationRequest) -> ChatEntry:
	var entry := _new_entry(ChatEntry.EntryKind.ELICITATION)
	entry.elicitation = request
	entry.text = request.message
	pending_elicitations.append(request)
	_hide_question_call(request)
	request.resolved.connect(_on_request_resolved.bind(entry.id), CONNECT_ONE_SHOT)
	_push(entry)
	elicitation_requested.emit(request)
	return entry


## El tool call que originó la pregunta (mismo toolCallId o, si el agente no lo manda, uno sin
## terminar del último grupo con el mismo título) sale del grupo de herramientas.
func _hide_question_call(request: ElicitationRequest) -> void:
	var id := request.tool_call_id
	if id.is_empty():
		var group: ChatEntry = _entries.back() if not _entries.is_empty() else null
		if group == null or group.kind != ChatEntry.EntryKind.TOOL_GROUP:
			for i in range(_entries.size() - 1, -1, -1):
				if _entries[i].kind == ChatEntry.EntryKind.TOOL_GROUP:
					group = _entries[i]
					break
		if group == null or group.kind != ChatEntry.EntryKind.TOOL_GROUP:
			return
		for candidate_id: String in group.tool_call_ids:
			var candidate: ToolCall = _tool_calls.get(candidate_id)
			if candidate and not candidate.is_finished() and candidate.title.strip_edges() == request.message.strip_edges():
				id = candidate_id
		if id.is_empty():
			return
	_question_calls[id] = true
	var call: ToolCall = _tool_calls.get(id)
	if call and call.parent_id.is_empty():
		_detach(call)


## Notificación `elicitation/complete` (m11-17): el flujo por URL con ese `elicitation_id` terminó.
func complete_elicitation(elicitation_id: String) -> void:
	if elicitation_id.is_empty():
		return
	for entry: ChatEntry in _entries:
		if entry.kind == ChatEntry.EntryKind.ELICITATION and entry.elicitation != null:
			var req: ElicitationRequest = entry.elicitation
			if req.elicitation_id == elicitation_id and req.mode == ElicitationRequest.MODE_URL:
				req.completed_by_agent = true
				# El usuario no abrió el enlace desde acá: se cierra sin decir que aceptó.
				if req.is_pending():
					req.cancel()
				else:
					entry_updated.emit(entry)


## Al cancelar el turno, los permisos y formularios pendientes se responden como cancelados (spec §4.1).
## Un permiso o una pregunta se resolvió: sale de los pendientes y su tarjeta se actualiza. Va por
## método con el id de la entrada: una lambda con el pedido, la entrada y el modelo capturados era un
## ciclo mientras el pedido seguía pendiente, y el modelo no se liberaba nunca (m16-14).
func _on_request_resolved(_result: Variant, entry_id: int) -> void:
	for request: PermissionRequest in pending_permissions.duplicate():
		if not request.is_pending():
			pending_permissions.erase(request)
	for request: ElicitationRequest in pending_elicitations.duplicate():
		if not request.is_pending():
			pending_elicitations.erase(request)
	for i in range(_entries.size() - 1, -1, -1):
		if _entries[i].id == entry_id:
			entry_updated.emit(_entries[i])
			return


func cancel_pending_permissions() -> void:
	for request: PermissionRequest in pending_permissions.duplicate():
		request.cancel()
	for elicitation: ElicitationRequest in pending_elicitations.duplicate():
		elicitation.cancel()


func notify_entry_changed(entry: ChatEntry) -> void:
	entry_updated.emit(entry)


# --- session/update ------------------------------------------------------------------------------

## Aplica un `update` de session/update. Devuelve false si la variante es desconocida.
## Lo que hace un subagente (Claude Code lo marca con `_meta.claudeCode.parentToolUseId`) no va a la
## conversación principal: sus tool calls y su texto quedan en el tool call que lo lanzó.
func apply_update(update: Dictionary) -> bool:
	var kind := str(update.get("sessionUpdate", ""))
	var parent := parent_tool_call_id(update)
	if not parent.is_empty():
		match kind:
			"agent_message_chunk":
				_append_subagent_text(parent, update)
				return true
			"agent_thought_chunk", "user_message_chunk", "plan":
				return true
			"tool_call":
				_apply_tool_call(update, true, parent)
				return true
			"tool_call_update":
				_apply_tool_call(update, false, parent)
				return true
	match kind:
		"agent_message_chunk":
			_append_chunk(ChatEntry.EntryKind.AGENT, update)
		"agent_thought_chunk":
			_append_chunk(ChatEntry.EntryKind.THOUGHT, update)
		"user_message_chunk":
			_append_chunk(ChatEntry.EntryKind.USER, update)
		"tool_call":
			_apply_tool_call(update, true)
		"tool_call_update":
			_apply_tool_call(update, false)
		"plan":
			_apply_plan(update.get("entries", []) if update.get("entries") is Array else [])
		"available_commands_update":
			commands = update.get("availableCommands", []) if update.get("availableCommands") is Array else []
			commands_changed.emit(commands)
		"current_mode_update":
			_apply_modes(str(update.get("currentModeId", "")), agent_modes)
		"config_option_update", "config_options_update":
			if update.get("configOptions") is Array:
				config_options = update.configOptions
				config_options_changed.emit(config_options)
		"session_info_update":
			if update.get("title") is String:
				title = update.title
				title_changed.emit(title)
		"usage_update":
			usage_used = int(update.get("used", usage_used))
			usage_size = int(update.get("size", usage_size))
			var cost: Variant = update.get("cost")
			if cost is Dictionary and (cost.get("amount") is float or cost.get("amount") is int):
				cost_amount = float(cost.amount)
				cost_currency = str(cost.get("currency", ""))
			usage_changed.emit(usage_used, usage_size)
		"subagent_update":
			_apply_subagent_update(update)
		"session_message":
			_link_subagent(update)
		"compaction_update":
			_apply_compaction(update)
		_:
			return false
	return true


## true si `session_id` es la sesión de un subagente que anunció el agente.
func is_subagent_session(session_id: String) -> bool:
	return _subagent_sessions.has(session_id)


## Aplica un update de la sesión de un subagente: va al tool call que lo lanzó, como los que marca
## `parentToolUseId`. false si la sesión no es de un subagente conocido.
func apply_child_update(session_id: String, update: Dictionary) -> bool:
	var info: Dictionary = _subagent_sessions.get(session_id, {})
	if info.is_empty():
		return false
	var kind := str(update.get("sessionUpdate", ""))
	if kind in ["subagent_update", "session_message"]:
		return apply_update(update)
	if not kind in ["agent_message_chunk", "agent_thought_chunk", "user_message_chunk", "plan", "tool_call", "tool_call_update"]:
		return true
	if parent_tool_call_id(update).is_empty():
		if str(info.launch).is_empty():
			return true
		update = update.duplicate()
		var meta: Dictionary = (update.get("_meta") as Dictionary).duplicate(true) if update.get("_meta") is Dictionary else {}
		var claude: Dictionary = meta.get("claudeCode") if meta.get("claudeCode") is Dictionary else {}
		claude["parentToolUseId"] = info.launch
		meta["claudeCode"] = claude
		update["_meta"] = meta
	return apply_update(update)


## Anuncio o cambio de estado de un subagente (`subagent_update`, sessionId = el del hijo).
func _apply_subagent_update(update: Dictionary) -> void:
	var child := str(update.get("sessionId", ""))
	if child.is_empty():
		return
	if not _subagent_sessions.has(child):
		_subagent_sessions[child] = {"state": "", "title": "", "description": "", "launch": ""}
	var info: Dictionary = _subagent_sessions[child]
	if update.get("state") is Dictionary:
		info.state = str((update.state as Dictionary).get("state", ""))
	for key: String in ["title", "description"]:
		if update.get(key) is String:
			info[key] = update[key]
	_sync_subagent(child)


## El prompt de un lanzamiento llega como session_message con el id del tool call de Agent/Task.
func _link_subagent(update: Dictionary) -> void:
	var child := str(update.get("recipientSessionId", ""))
	var launch := str(update.get("messageId", ""))
	if not _subagent_sessions.has(child) or not _tool_calls.has(launch):
		return
	_subagent_sessions[child].launch = launch
	_sync_subagent(child)


func _sync_subagent(child: String) -> void:
	var info: Dictionary = _subagent_sessions[child]
	var call: ToolCall = _tool_calls.get(str(info.launch))
	if call == null:
		return
	call.subagent_session_id = child
	call.subagent_state = info.state
	_emit_tool_call_changed(call)


## Fin del turno (resultado de session/prompt).
func finish_turn(stop_reason: String) -> void:
	last_stop_reason = stop_reason
	if stop_reason == "cancelled":
		cancel_unfinished_tool_calls()
	match stop_reason:
		"max_tokens":
			add_notice(I18n.t("The agent cut the response short: it hit the token limit."), ChatEntry.NoticeLevel.WARNING)
		"max_turn_requests":
			add_notice(I18n.t("The agent hit the maximum number of requests per turn."), ChatEntry.NoticeLevel.WARNING)
		"refusal":
			add_notice(I18n.t("The agent refused to continue with this request."), ChatEntry.NoticeLevel.WARNING)
		"cancelled":
			add_notice(I18n.t("Turn cancelled."))
	if state in [SessionState.PROMPTING, SessionState.CANCELLING]:
		set_state(SessionState.READY)
	turn_finished.emit(stop_reason)


## Al cancelar: los tool calls sin terminar quedan `cancelled` (spec §4.1).
func cancel_unfinished_tool_calls() -> void:
	for id: String in _tool_calls:
		var call: ToolCall = _tool_calls[id]
		if not call.is_finished():
			call.set_status(ToolCall.STATUS_CANCELLED)
			_emit_tool_call_changed(call)


func _append_chunk(kind: ChatEntry.EntryKind, update: Dictionary) -> void:
	var text := content_to_text(update.get("content"))
	if text.is_empty():
		return
	var message_id := str(update.get("messageId", "")) if update.get("messageId") != null else ""
	var last: ChatEntry = _entries.back() if not _entries.is_empty() else null
	if last and last.kind == kind and (message_id.is_empty() or last.message_id.is_empty() or last.message_id == message_id):
		last.text += text
		if last.message_id.is_empty():
			last.message_id = message_id
		entry_updated.emit(last)
		return
	var entry := _new_entry(kind)
	entry.text = text
	entry.message_id = message_id
	_push(entry)


func _apply_tool_call(data: Dictionary, is_new: bool, parent: String = "") -> void:
	var id := str(data.get("toolCallId", ""))
	if id.is_empty():
		return
	var call: ToolCall = _tool_calls.get(id)
	if call == null:
		# Un update de un id desconocido también crea el tool call (ACP lo permite).
		call = _new_tool_call(id, parent)
	else:
		if is_new:
			call.content = []
		if not parent.is_empty() and call.parent_id.is_empty():
			# Un pedido de permiso puede llegar antes que el update que dice de qué subagente es.
			_reparent(call, parent)
	call.apply(data)
	_apply_terminal_meta(data)
	_sync_terminal_blocks(call)
	_emit_tool_call_changed(call)


## Los terminales del agente en esta sesión (m11-99), en el orden en que se abrieron.
func terminal_ids() -> PackedStringArray:
	return PackedStringArray(_terminal_outputs.keys())


## {output, exit_code} de un terminal, o {}.
func terminal_info(terminal_id: String) -> Dictionary:
	return _terminal_outputs.get(terminal_id, {})


## Actualiza la salida de un terminal ACP (m11-15) y refresca los tool calls que lo muestran.
func set_terminal_output(terminal_id: String, output: String, exit_code: Variant = null) -> void:
	if terminal_id.is_empty():
		return
	var current: Dictionary = _terminal_outputs.get(terminal_id, {})
	var resolved_exit: Variant = exit_code if exit_code != null else current.get("exit_code")
	_terminal_outputs[terminal_id] = {"output": output, "exit_code": resolved_exit}
	for call_id: String in _tool_calls:
		var call: ToolCall = _tool_calls[call_id]
		if _sync_terminal_blocks(call):
			_emit_tool_call_changed(call)


func _apply_terminal_meta(data: Dictionary) -> void:
	var meta: Variant = data.get("_meta")
	if not meta is Dictionary:
		return
	var exit_code: Variant = null
	if meta.get("terminal_exit") is Dictionary:
		exit_code = (meta.terminal_exit as Dictionary).get("exit_code")
	if meta.get("terminal_output") is Dictionary:
		var out: Dictionary = meta.terminal_output
		set_terminal_output(str(out.get("terminal_id", "")), str(out.get("data", "")), exit_code)
	elif meta.get("terminal_output_delta") is Dictionary:
		var delta: Dictionary = meta.terminal_output_delta
		var tid := str(delta.get("terminal_id", ""))
		var prev := str((_terminal_outputs.get(tid, {}) as Dictionary).get("output", ""))
		set_terminal_output(tid, prev + str(delta.get("data", "")), exit_code)


func _sync_terminal_blocks(call: ToolCall) -> bool:
	var changed := false
	for i in call.content.size():
		var block: Variant = call.content[i]
		if not block is Dictionary or block.get("type") != "terminal":
			continue
		var tid := str(block.get("terminalId", ""))
		if tid.is_empty() or not _terminal_outputs.has(tid):
			continue
		var info: Dictionary = _terminal_outputs[tid]
		var out := str(info.get("output", ""))
		var code: Variant = info.get("exit_code")
		if block.get("output") != out or block.get("exitCode") != code:
			var updated: Dictionary = (block as Dictionary).duplicate()
			updated["output"] = out
			if code != null:
				updated["exitCode"] = code
			call.content[i] = updated
			changed = true
	return changed


## Un tool call nuevo: dentro del subagente `parent` o, sin padre, en el grupo del final de la
## conversación (o en uno nuevo).
func _new_tool_call(id: String, parent: String) -> ToolCall:
	var call := ToolCall.new()
	call.id = id
	call.started_msec = Time.get_ticks_msec()
	call.from_history = replaying
	_tool_calls[id] = call
	_attach(call, parent)
	return call


func _attach(call: ToolCall, parent: String) -> void:
	if not parent.is_empty() and parent != call.id and not _is_descendant(parent, call.id):
		var owner: ToolCall = _tool_calls.get(parent)
		if owner == null:
			owner = _new_tool_call(parent, "")
		call.parent_id = parent
		owner.child_ids.append(call.id)
		_set_group(call, _group_of_call.get(parent))
		return
	if _question_calls.has(call.id):
		return
	var group: ChatEntry = _entries.back() if not _entries.is_empty() else null
	if group == null or group.kind != ChatEntry.EntryKind.TOOL_GROUP:
		group = _push(_new_entry(ChatEntry.EntryKind.TOOL_GROUP))
	group.tool_call_ids.append(call.id)
	_set_group(call, group)


## Pasa un tool call de la conversación principal al subagente `parent`.
func _reparent(call: ToolCall, parent: String) -> void:
	if parent == call.id or _is_descendant(parent, call.id):
		return
	_detach(call)
	_attach(call, parent)


## Saca un tool call de su grupo (y el grupo, si queda vacío).
func _detach(call: ToolCall) -> void:
	var group: ChatEntry = _group_of_call.get(call.id)
	_group_of_call.erase(call.id)
	if group and group.tool_call_ids.has(call.id):
		group.tool_call_ids.remove_at(group.tool_call_ids.find(call.id))
		if group.tool_call_ids.is_empty():
			_entries.erase(group)
			entry_removed.emit(group)
		else:
			entry_updated.emit(group)


## true si `id` es `ancestor` o está dentro de sus subagentes.
func _is_descendant(id: String, ancestor: String) -> bool:
	var current: ToolCall = _tool_calls.get(id)
	var steps := 0
	while current and steps < 64:
		if current.id == ancestor:
			return true
		current = _tool_calls.get(current.parent_id)
		steps += 1
	return false


## La vista de un subagente vive en el grupo de su tool call: sus hijos avisan a ese grupo.
func _set_group(call: ToolCall, group: ChatEntry) -> void:
	if group:
		_group_of_call[call.id] = group
	else:
		_group_of_call.erase(call.id)
	for child_id: String in call.child_ids:
		var child: ToolCall = _tool_calls.get(child_id)
		if child:
			_set_group(child, group)


func _append_subagent_text(parent: String, update: Dictionary) -> void:
	var text := content_to_text(update.get("content"))
	if text.is_empty():
		return
	var call: ToolCall = _tool_calls.get(parent)
	if call == null:
		call = _new_tool_call(parent, "")
	call.append_subagent_text(text)
	_emit_tool_call_changed(call)


## El plan del tool call `id` tiene tarjeta de aprobación (m11-22): su fila muestra una línea corta.
func mark_plan_card(id: String) -> void:
	var call: ToolCall = _tool_calls.get(id)
	if call == null or call.plan_card:
		return
	call.plan_card = true
	_emit_tool_call_changed(call)


func _emit_tool_call_changed(call: ToolCall) -> void:
	var owner_group: ChatEntry = _group_of_call.get(call.id)
	tool_call_changed.emit(call, owner_group)
	if owner_group:
		entry_updated.emit(owner_group)


func _apply_plan(entries_data: Array) -> void:
	plan = entries_data
	if _plan_entry == null or _entries.is_empty() or _entries.back() != _plan_entry:
		# El plan se muestra donde aparece por última vez en la conversación.
		if _plan_entry:
			_entries.erase(_plan_entry)
			entry_removed.emit(_plan_entry)
		_plan_entry = _new_entry(ChatEntry.EntryKind.PLAN)
		_plan_entry.plan = plan
		_push(_plan_entry)
	else:
		_plan_entry.plan = plan
		entry_updated.emit(_plan_entry)
	plan_changed.emit(plan)


func _apply_modes(current_id: String, modes: Variant) -> void:
	current_agent_mode = current_id
	agent_modes = modes if modes is Array else []
	agent_modes_changed.emit(current_agent_mode, agent_modes)


func _new_entry(kind: ChatEntry.EntryKind) -> ChatEntry:
	var entry := ChatEntry.new()
	entry.id = _next_entry_id
	_next_entry_id += 1
	entry.kind = kind
	entry.created_unix = Time.get_unix_time_from_system()
	entry.event_index = event_cursor
	return entry


func _push(entry: ChatEntry) -> ChatEntry:
	_entries.append(entry)
	entry_added.emit(entry)
	return entry


## Subagentes (Agent/Task) que siguen trabajando, en el orden en que arrancaron.
func running_subagents() -> Array[ToolCall]:
	var running: Array[ToolCall] = []
	for id: String in _tool_calls:
		var call: ToolCall = _tool_calls[id]
		if call.is_subagent() and call.is_working():
			running.append(call)
	running.sort_custom(func(a: ToolCall, b: ToolCall) -> bool: return a.started_msec < b.started_msec)
	return running


## Grupo (TOOL_GROUP) donde se ve el tool call `id`, o null.
func group_of_call(id: String) -> ChatEntry:
	return _group_of_call.get(id)


## Id del tool call de Agent/Task cuyo subagente mandó este update (`_meta.claudeCode.parentToolUseId`
## del adaptador de Claude Code), o "".
static func parent_tool_call_id(update: Dictionary) -> String:
	var meta: Variant = update.get("_meta")
	if not meta is Dictionary or not meta.get("claudeCode") is Dictionary:
		return ""
	var parent: Variant = meta.claudeCode.get("parentToolUseId")
	return parent if parent is String else ""


## Texto de un ContentBlock de ACP. Los bloques no textuales se resumen.
static func content_to_text(block: Variant) -> String:
	if not block is Dictionary:
		return ""
	match str(block.get("type", "")):
		"text":
			return str(block.get("text", ""))
		"image":
			return I18n.t("[image]")
		"audio":
			return "[audio]"
		"resource_link":
			return "[%s](%s)" % [block.get("name", block.get("uri", "")), block.get("uri", "")]
		"resource":
			var resource: Variant = block.get("resource")
			if resource is Dictionary and resource.get("text") is String:
				return str(resource.text)
			return I18n.t("[resource]")
	return ""
