@tool
extends RefCounted
## Settings por usuario (spec §11): perfiles de agentes, color de acento y demás, en EditorSettings
## con el prefijo `godot_agent/`. Sin EditorSettings (tests headless) guarda en memoria.

signal changed(key: String)

const AgentProfile := preload("agent_profile.gd")
const AtomicFile := preload("atomic_file.gd")
const LlmProfile := preload("../completion/llm/llm_profile.gd")
const ExternalMcpServers := preload("res://addons/forge_agent/session/external_mcp_servers.gd")

const PREFIX := "godot_agent/"
const KEY_PROFILES := "agents/profiles"
const KEY_ACCENT := "ui/accent_color"
const KEY_LAST_PROFILE := "agents/last_profile"
## Cuentas de los agentes (carpetas de configuración) que el usuario agregó a mano, por variable
## ({"CLAUDE_CONFIG_DIR": ["/…/trabajo"]}), y la última elegida por perfil ({"claude-code": "/…"},
## "" = la del perfil): con ella arrancan las pestañas nuevas.
const KEY_ACCOUNTS := "agents/accounts"
const KEY_LAST_ACCOUNT := "agents/last_account"
## El modelo de cada modo del harness, por perfil (m11-38): ver core/mode_models.gd.
const KEY_MODE_MODELS := "agents/models_by_mode"
## La asignación por defecto de agentes por etapa del One-shot (m6-20): {"spec": {...}, "qa": {...}},
## la última que se usó. Es opt-in en cada run.
const KEY_STAGE_AGENTS := "agents/oneshot_stage_agents"
## El perfil de la segunda opinión (m11-28): "" = ninguno.
const KEY_SECOND_OPINION := "agents/second_opinion"
## Ya se quitaron los presets viejos (m12-37).
const KEY_PRESETS_RETIRED := "agents/presets_retired"
## Perfiles que se preseteaban hasta 0.1.7 y ya no sirven: Gemini CLI se discontinuó (lo reemplaza
## Antigravity) y el Codex venía sin comando. Sin `default`: no cuenta para comparar.
const RETIRED_PRESETS: Array[Dictionary] = [
	{"id": "gemini-cli", "display_name": "Gemini CLI", "command": "gemini", "args": [], "env": {}},
	{"id": "codex", "display_name": "Codex", "command": "", "args": [], "env": {}},
]
## Puerto del server MCP (0 = aleatorio en cada arranque).
const KEY_MCP_PORT := "mcp/port"
## MCP servers de terceros para todos los proyectos del usuario (m7-34).
const KEY_MCP_SERVERS := "mcp/servers"
## Comandos que vienen en un proyecto (checks del fin de turno, m11-31) aprobados en esta máquina:
## `{clave: fecha}`, con la clave de TurnChecks.approval_key (proyecto + texto exacto).
const KEY_APPROVED_COMMANDS := "security/approved_commands"
## Ya se mostró el aviso largo de los MCP servers del proyecto frenados por no estar aprobados (m13-31).
const KEY_MCP_APPROVAL_EXPLAINED := "security/mcp_approval_explained"
## Cuota del plan (spec §10.1, §9.5): umbrales en %, pausa del One-shot y qué hacer al reiniciarse.
const KEY_QUOTA_WARN := "quota/warn_percent"
const KEY_QUOTA_PAUSE := "quota/pause_percent"
const KEY_QUOTA_PAUSE_ENABLED := "quota/pause_enabled"
const KEY_QUOTA_RESUME := "quota/resume_mode"
const KEY_QUOTA_RESERVE := "quota/reserve_accounts"
const RESUME_AUTO := 0
const RESUME_CONFIRM := 1
const KEY_DOCK_SLOT := "ui/dock_slot"
## Al abrir el editor (m12-12): el dock muestra las sesiones anteriores o continúa la última.
const KEY_ON_OPEN := "ui/on_open"
const ON_OPEN_LIST := 0
const ON_OPEN_CONTINUE := 1
## Idioma de la interfaz (D46): "auto" (el del editor), "en", "es".
const KEY_LANGUAGE := "ui/language"
## Actualizaciones del addon (m7-38): buscar al abrir el editor (una vez por día), cuándo se buscó
## por última vez (unix) y la versión a la que se le dijo «Después».
const KEY_UPDATE_CHECK := "update/check_on_start"
## Un run manual del juego que para con un error ofrece «Arreglar con el agente» en el dock (m11-55).
const KEY_RUN_ERROR_FIX := "runs/offer_fix_on_error"
## Con la ventana del editor sin foco, avisar fuera del editor cuando el agente termina o espera (m11-40).
const KEY_NOTIFY_UNFOCUSED := "ui/notify_when_unfocused"
## El Agent Log también a disco (user://godot_agent/logs/). Apagado: solo en memoria.
const KEY_SAVE_LOG := "advanced/save_agent_log"
const KEY_UPDATE_LAST_CHECK := "update/last_check"
const KEY_UPDATE_DISMISSED := "update/dismissed_version"
## Completado predictivo (spec §16.10): on/off global, debounce local y umbral/margen del ranker.
const KEY_COMPLETION_ENABLED := "completion/enabled"
const KEY_COMPLETION_DEBOUNCE := "completion/local_debounce_ms"
const KEY_COMPLETION_THRESHOLD := "completion/threshold"
const KEY_COMPLETION_MARGIN := "completion/margin"
## Sugerencias de varias líneas y su máximo; fuentes locales activas; carpetas de corpus extra
## (otros proyectos propios) para el n-gram.
const KEY_COMPLETION_MULTILINE := "completion/multiline"
const KEY_COMPLETION_MAX_LINES := "completion/max_lines"
const KEY_COMPLETION_SOURCE_PREFIX := "completion/sources/"
const COMPLETION_SOURCES: PackedStringArray = ["rule", "retrieval", "ngram", "history"]
const KEY_COMPLETION_EXTRA_CORPUS := "completion/extra_corpus"
## Modo (spec §16.1): solo local, híbrido o solo LLM. Perfiles LLM (sin keys), el activo y
## los parámetros del pedido (§16.10). `llm_marker`: matiz para distinguir las sugerencias del LLM.
## `log_raw`: el log incluye el código (apagado: nunca se loguea código).
const KEY_COMPLETION_MODE := "completion/mode"
const COMPLETION_MODES: PackedStringArray = ["local", "hybrid", "llm"]
const KEY_COMPLETION_LLM_PROFILES := "completion/llm/profiles"
const KEY_COMPLETION_LLM_ACTIVE := "completion/llm/active"
const KEY_COMPLETION_LLM_DEBOUNCE := "completion/llm/debounce_ms"
const KEY_COMPLETION_LLM_PREFIX := "completion/llm/prefix_chars"
const KEY_COMPLETION_LLM_SUFFIX := "completion/llm/suffix_chars"
const KEY_COMPLETION_LLM_CONTEXT := "completion/llm/context_tokens"
const KEY_COMPLETION_LLM_MARKER := "completion/llm/marker"
const KEY_COMPLETION_LOG_RAW := "completion/log_raw"
## Nombres de las constantes de slot (iguales en EditorPlugin y EditorDock), en el orden del setting.
const DOCK_SLOTS: PackedStringArray = ["DOCK_SLOT_RIGHT_UL", "DOCK_SLOT_RIGHT_BL", "DOCK_SLOT_LEFT_UL", "DOCK_SLOT_LEFT_BL"]

const DEFAULT_ACCENT := Color("#f0a85a")
## Listas guardadas como Array de Dictionary (editables en Editor Settings); hasta 0.1.15 eran texto
## JSON y se convierten al cargar.
const LIST_KEYS: PackedStringArray = [KEY_PROFILES, KEY_MCP_SERVERS, KEY_COMPLETION_LLM_PROFILES]
const DICTIONARY_LIST_HINT := "27:"  # TYPE_DICTIONARY: cada elemento, un Dictionary

var _editor_settings: Object  # EditorSettings (m20-07)
var _memory: Dictionary = {}
## Fuera del editor (la app aparte, m20): `_memory` se lee de este ConfigFile y se guarda en cada cambio.
var _file: String = ""


func _init(editor_settings: Object = null, file_path: String = "") -> void:
	_editor_settings = editor_settings
	if _editor_settings == null and not file_path.is_empty():
		_file = file_path
		_load_file()
	if _editor_settings:
		for key: String in LIST_KEYS:
			_migrate_json_list(key)
		_declare(KEY_ACCENT, DEFAULT_ACCENT, TYPE_COLOR)
		_declare(KEY_PROFILES, [], TYPE_ARRAY, PROPERTY_HINT_TYPE_STRING, DICTIONARY_LIST_HINT)
		_declare(KEY_LAST_PROFILE, "", TYPE_STRING)
		_declare(KEY_ACCOUNTS, {}, TYPE_DICTIONARY)
		_declare(KEY_LAST_ACCOUNT, {}, TYPE_DICTIONARY)
		_declare(KEY_MODE_MODELS, {}, TYPE_DICTIONARY)
		_declare(KEY_STAGE_AGENTS, {}, TYPE_DICTIONARY)
		_declare(KEY_SECOND_OPINION, "", TYPE_STRING)
		_declare(KEY_PRESETS_RETIRED, false, TYPE_BOOL)
		_declare(KEY_MCP_PORT, 0, TYPE_INT, PROPERTY_HINT_RANGE, "0,65535,1")
		_declare(KEY_MCP_SERVERS, [], TYPE_ARRAY, PROPERTY_HINT_TYPE_STRING, DICTIONARY_LIST_HINT)
		_declare(KEY_APPROVED_COMMANDS, {}, TYPE_DICTIONARY)
		_declare(KEY_MCP_APPROVAL_EXPLAINED, false, TYPE_BOOL)
		_declare(KEY_QUOTA_WARN, 75, TYPE_INT, PROPERTY_HINT_RANGE, "1,100,1,suffix:%")
		_declare(KEY_QUOTA_PAUSE, 90, TYPE_INT, PROPERTY_HINT_RANGE, "1,100,1,suffix:%")
		_declare(KEY_QUOTA_PAUSE_ENABLED, true, TYPE_BOOL)
		_declare(KEY_QUOTA_RESUME, RESUME_AUTO, TYPE_INT, PROPERTY_HINT_ENUM, "Resume automatically,Wait for confirmation")
		_declare(KEY_QUOTA_RESERVE, false, TYPE_BOOL)
		_declare(KEY_LANGUAGE, "auto", TYPE_STRING, PROPERTY_HINT_ENUM, "auto,en,es")
		_declare(KEY_UPDATE_CHECK, true, TYPE_BOOL)
		_declare(KEY_RUN_ERROR_FIX, true, TYPE_BOOL)
		_declare(KEY_NOTIFY_UNFOCUSED, true, TYPE_BOOL)
		_declare(KEY_SAVE_LOG, false, TYPE_BOOL)
		_declare(KEY_UPDATE_LAST_CHECK, 0, TYPE_INT)
		_declare(KEY_UPDATE_DISMISSED, "", TYPE_STRING)
		_declare(KEY_DOCK_SLOT, 0, TYPE_INT, PROPERTY_HINT_ENUM, "Right top,Right bottom,Left top,Left bottom")
		_declare(KEY_ON_OPEN, ON_OPEN_LIST, TYPE_INT, PROPERTY_HINT_ENUM, "Show the previous sessions,Continue the last session")
		_declare(KEY_COMPLETION_ENABLED, true, TYPE_BOOL)
		_declare(KEY_COMPLETION_DEBOUNCE, 30, TYPE_INT, PROPERTY_HINT_RANGE, "0,200,1,suffix:ms")
		_declare(KEY_COMPLETION_THRESHOLD, 0.5, TYPE_FLOAT, PROPERTY_HINT_RANGE, "0.05,1,0.01")
		_declare(KEY_COMPLETION_MARGIN, 0.12, TYPE_FLOAT, PROPERTY_HINT_RANGE, "0,0.5,0.01")
		_declare(KEY_COMPLETION_MULTILINE, true, TYPE_BOOL)
		_declare(KEY_COMPLETION_MAX_LINES, 8, TYPE_INT, PROPERTY_HINT_RANGE, "1,16,1")
		for source: String in COMPLETION_SOURCES:
			_declare(KEY_COMPLETION_SOURCE_PREFIX + source, true, TYPE_BOOL)
		_declare(KEY_COMPLETION_EXTRA_CORPUS, PackedStringArray(), TYPE_PACKED_STRING_ARRAY, PROPERTY_HINT_TYPE_STRING, "%d/%d:" % [TYPE_STRING, PROPERTY_HINT_GLOBAL_DIR])
		_declare(KEY_COMPLETION_MODE, 0, TYPE_INT, PROPERTY_HINT_ENUM, "Local only,Hybrid,LLM only")
		_declare(KEY_COMPLETION_LLM_PROFILES, LlmProfile.defaults(), TYPE_ARRAY, PROPERTY_HINT_TYPE_STRING, DICTIONARY_LIST_HINT)
		_declare(KEY_COMPLETION_LLM_ACTIVE, "", TYPE_STRING)
		_declare(KEY_COMPLETION_LLM_DEBOUNCE, 200, TYPE_INT, PROPERTY_HINT_RANGE, "75,1000,1,suffix:ms")
		_declare(KEY_COMPLETION_LLM_PREFIX, 4000, TYPE_INT, PROPERTY_HINT_RANGE, "200,32000,100")
		_declare(KEY_COMPLETION_LLM_SUFFIX, 1000, TYPE_INT, PROPERTY_HINT_RANGE, "0,16000,100")
		_declare(KEY_COMPLETION_LLM_CONTEXT, 2000, TYPE_INT, PROPERTY_HINT_RANGE, "0,16000,50")
		_declare(KEY_COMPLETION_LLM_MARKER, true, TYPE_BOOL)
		_declare(KEY_COMPLETION_LOG_RAW, false, TYPE_BOOL)


func get_value(key: String, default_value: Variant = null) -> Variant:
	if _editor_settings:
		var full := PREFIX + key
		return _editor_settings.get_setting(full) if _editor_settings.has_setting(full) else default_value
	return _memory.get(key, default_value)


func set_value(key: String, value: Variant) -> void:
	if _editor_settings:
		_editor_settings.set_setting(PREFIX + key, value)
	else:
		_memory[key] = value
		if not _file.is_empty():
			_save_file()
	changed.emit(key)


func _load_file() -> void:
	if not FileAccess.file_exists(_file):
		return
	var text := FileAccess.get_file_as_string(_file)
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		# Roto: se aparta para que el primer cambio no lo pise, y se arranca de cero.
		DirAccess.rename_absolute(ProjectSettings.globalize_path(_file), ProjectSettings.globalize_path(_file) + ".broken")
		push_error("Godot Agent: the settings in %s could not be read; moved to .broken" % _file)
		return
	var loaded: Dictionary = json.data
	for key: Variant in loaded:
		_memory[str(key)] = _decode_value(loaded[key])


func _save_file() -> void:
	var payload := {}
	for key: Variant in _memory:
		payload[str(key)] = _encode_value(_memory[key])
	var error := AtomicFile.write_text(_file, JSON.stringify(payload, "\t"))
	if error != OK:
		push_error("Godot Agent: could not save the settings to %s (%s)" % [_file, error_string(error)])


static func _encode_value(value: Variant) -> Variant:
	if value is Color:
		return {"__godot_color__": (value as Color).to_html(true)}
	return value


static func _decode_value(value: Variant) -> Variant:
	if value is Dictionary and value.size() == 1 and value.has("__godot_color__"):
		var hex := str(value["__godot_color__"])
		return Color.html(hex) if Color.html_is_valid(hex) else DEFAULT_ACCENT
	return value


func accent_color() -> Color:
	var value: Variant = get_value(KEY_ACCENT, DEFAULT_ACCENT)
	return value if value is Color else DEFAULT_ACCENT


## Una lista de Dictionary guardada: el Array, o el texto JSON de las versiones viejas. null si no hay.
func get_list(key: String) -> Variant:
	var raw: Variant = get_value(key, null)
	if raw is String:
		raw = JSON.parse_string(raw) if not raw.is_empty() else null
	return (raw as Array).duplicate(true) if raw is Array else null


func profiles() -> Array[AgentProfile]:
	var result: Array[AgentProfile] = []
	var data: Variant = get_list(KEY_PROFILES)
	if not data is Array:
		return result
	for item: Variant in data:
		if item is Dictionary:
			var profile: AgentProfile = AgentProfile.from_dict(item)
			if not profile.id.is_empty():
				result.append(profile)
	return result


func save_profiles(list: Array[AgentProfile]) -> void:
	var data: Array = []
	for profile: AgentProfile in list:
		data.append(profile.to_dict())
	set_value(KEY_PROFILES, data)


## Quita una sola vez los presets viejos que siguen tal como venían (uno editado se queda).
## Devuelve los nombres quitados, para el log.
func retire_old_presets() -> PackedStringArray:
	var removed: PackedStringArray = []
	if bool(get_value(KEY_PRESETS_RETIRED, false)):
		return removed
	var kept: Array[AgentProfile] = []
	for candidate: AgentProfile in profiles():
		if _is_retired_preset(candidate):
			removed.append(candidate.display_name)
			if str(get_value(KEY_LAST_PROFILE, "")) == candidate.id:
				set_value(KEY_LAST_PROFILE, "")
		else:
			kept.append(candidate)
	if not removed.is_empty():
		save_profiles(kept)
	set_value(KEY_PRESETS_RETIRED, true)
	return removed


static func _is_retired_preset(candidate: AgentProfile) -> bool:
	var data := candidate.to_dict()
	data.erase("default")
	for preset: Dictionary in RETIRED_PRESETS:
		if data == preset:
			return true
	return false


func profile(id: String) -> AgentProfile:
	for candidate: AgentProfile in profiles():
		if candidate.id == id:
			return candidate
	return null


## El último usado, si sigue existiendo; si no, el marcado como default; si no, el primero.
func active_profile() -> AgentProfile:
	var list := profiles()
	var last := str(get_value(KEY_LAST_PROFILE, ""))
	for candidate: AgentProfile in list:
		if candidate.id == last:
			return candidate
	for candidate: AgentProfile in list:
		if candidate.is_default:
			return candidate
	return list[0] if not list.is_empty() else null


## El agente de la segunda opinión (m11-28), o null si no hay uno elegido o ya no existe.
func second_opinion_profile() -> AgentProfile:
	var id := str(get_value(KEY_SECOND_OPINION, ""))
	return profile(id) if not id.is_empty() else null


func set_active_profile(id: String) -> void:
	set_value(KEY_LAST_PROFILE, id)


## Carpetas de cuentas agregadas a mano para la variable `variable`.
func accounts(variable: String) -> PackedStringArray:
	var all: Variant = get_value(KEY_ACCOUNTS, {})
	var list: Variant = (all as Dictionary).get(variable, []) if all is Dictionary else []
	return PackedStringArray(list) if list is PackedStringArray or list is Array else PackedStringArray()


func add_account(variable: String, dir: String) -> void:
	var list := accounts(variable)
	if variable.is_empty() or dir.is_empty() or list.has(dir):
		return
	list.append(dir)
	var all: Variant = get_value(KEY_ACCOUNTS, {})
	var data: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	data[variable] = list
	set_value(KEY_ACCOUNTS, data)


## La última cuenta elegida para el perfil `profile_id` ("" = la del perfil).
func last_account(profile_id: String) -> String:
	var all: Variant = get_value(KEY_LAST_ACCOUNT, {})
	return str((all as Dictionary).get(profile_id, "")) if all is Dictionary else ""


func set_last_account(profile_id: String, dir: String) -> void:
	var all: Variant = get_value(KEY_LAST_ACCOUNT, {})
	var data: Dictionary = (all as Dictionary).duplicate() if all is Dictionary else {}
	data[profile_id] = dir
	set_value(KEY_LAST_ACCOUNT, data)


func mcp_port() -> int:
	return clampi(int(get_value(KEY_MCP_PORT, 0)), 0, 65535)


func mcp_servers() -> Array:
	var data: Variant = get_list(KEY_MCP_SERVERS)
	return ExternalMcpServers.normalize_list(data if data is Array else [])


## Si el comando con esta clave (TurnChecks.approval_key) se aprobó en esta máquina.
func is_command_approved(key: String) -> bool:
	var approved: Variant = get_value(KEY_APPROVED_COMMANDS, {})
	return approved is Dictionary and (approved as Dictionary).has(key)


func approve_command(key: String) -> void:
	var approved: Variant = get_value(KEY_APPROVED_COMMANDS, {})
	var data: Dictionary = (approved as Dictionary).duplicate() if approved is Dictionary else {}
	data[key] = Time.get_date_string_from_system()
	set_value(KEY_APPROVED_COMMANDS, data)


func save_mcp_servers(list: Array) -> void:
	set_value(KEY_MCP_SERVERS, list.duplicate(true))


func quota_warn() -> float:
	return clampi(int(get_value(KEY_QUOTA_WARN, 75)), 1, 100) / 100.0


func quota_pause() -> float:
	return clampi(int(get_value(KEY_QUOTA_PAUSE, 90)), 1, 100) / 100.0


func quota_pause_enabled() -> bool:
	return bool(get_value(KEY_QUOTA_PAUSE_ENABLED, true))


func quota_resume_auto() -> bool:
	return int(get_value(KEY_QUOTA_RESUME, RESUME_AUTO)) == RESUME_AUTO


## Cadena de reserva (m6-21): al agotarse la cuota, el One-shot sigue con la siguiente cuenta del
## mismo agente en vez de pausar.
func quota_reserve_accounts() -> bool:
	return bool(get_value(KEY_QUOTA_RESERVE, false))


## Índice en DOCK_SLOTS.
func language() -> String:
	return str(get_value(KEY_LANGUAGE, "auto"))


func update_check_on_start() -> bool:
	return bool(get_value(KEY_UPDATE_CHECK, true))


func save_agent_log() -> bool:
	return bool(get_value(KEY_SAVE_LOG, false))


func offer_fix_on_run_error() -> bool:
	return bool(get_value(KEY_RUN_ERROR_FIX, true))


func notify_when_unfocused() -> bool:
	return bool(get_value(KEY_NOTIFY_UNFOCUSED, true))


func continue_on_open() -> bool:
	return int(get_value(KEY_ON_OPEN, ON_OPEN_LIST)) == ON_OPEN_CONTINUE


func dock_slot() -> int:
	return clampi(int(get_value(KEY_DOCK_SLOT, 0)), 0, DOCK_SLOTS.size() - 1)


func completion_enabled() -> bool:
	return bool(get_value(KEY_COMPLETION_ENABLED, true))


func completion_debounce_ms() -> int:
	return clampi(int(get_value(KEY_COMPLETION_DEBOUNCE, 30)), 0, 200)


func completion_threshold() -> float:
	return clampf(float(get_value(KEY_COMPLETION_THRESHOLD, 0.5)), 0.05, 1.0)


func completion_margin() -> float:
	return clampf(float(get_value(KEY_COMPLETION_MARGIN, 0.12)), 0.0, 0.5)


## Máximo de líneas por sugerencia (1 si el multilínea está apagado).
func completion_max_lines() -> int:
	if not bool(get_value(KEY_COMPLETION_MULTILINE, true)):
		return 1
	return clampi(int(get_value(KEY_COMPLETION_MAX_LINES, 8)), 1, 16)


## Fuentes locales activas: {rule, retrieval, ngram, history: bool}.
func completion_sources() -> Dictionary:
	var out := {}
	for source: String in COMPLETION_SOURCES:
		out[source] = bool(get_value(KEY_COMPLETION_SOURCE_PREFIX + source, true))
	return out


func completion_extra_corpus() -> PackedStringArray:
	var value: Variant = get_value(KEY_COMPLETION_EXTRA_CORPUS, PackedStringArray())
	return PackedStringArray(value) if value is PackedStringArray or value is Array else PackedStringArray()


## "local", "hybrid" o "llm".
func completion_mode() -> String:
	return COMPLETION_MODES[clampi(int(get_value(KEY_COMPLETION_MODE, 0)), 0, COMPLETION_MODES.size() - 1)]


func llm_profiles() -> Array[LlmProfile]:
	var result: Array[LlmProfile] = []
	var data: Variant = get_list(KEY_COMPLETION_LLM_PROFILES)
	if not data is Array:
		data = LlmProfile.defaults()
	for item: Variant in data:
		if item is Dictionary:
			var profile: LlmProfile = LlmProfile.from_dict(item)
			if profile and not profile.id.is_empty():
				result.append(profile)
	return result


func save_llm_profiles(list: Array[LlmProfile]) -> void:
	var data: Array = []
	for profile: LlmProfile in list:
		data.append(profile.to_dict())
	set_value(KEY_COMPLETION_LLM_PROFILES, data)


## El perfil LLM activo (el elegido, o el primero), o null si no hay ninguno.
func active_llm_profile() -> LlmProfile:
	var list := llm_profiles()
	var active := str(get_value(KEY_COMPLETION_LLM_ACTIVE, ""))
	for profile: LlmProfile in list:
		if profile.id == active:
			return profile
	return list[0] if not list.is_empty() else null


func llm_debounce_ms() -> int:
	return clampi(int(get_value(KEY_COMPLETION_LLM_DEBOUNCE, 200)), 75, 1000)


func llm_prefix_chars() -> int:
	return clampi(int(get_value(KEY_COMPLETION_LLM_PREFIX, 4000)), 200, 32000)


func llm_suffix_chars() -> int:
	return clampi(int(get_value(KEY_COMPLETION_LLM_SUFFIX, 1000)), 0, 16000)


func llm_context_tokens() -> int:
	return clampi(int(get_value(KEY_COMPLETION_LLM_CONTEXT, 2000)), 0, 16000)


func llm_marker() -> bool:
	return bool(get_value(KEY_COMPLETION_LLM_MARKER, true))


func completion_log_raw() -> bool:
	return bool(get_value(KEY_COMPLETION_LOG_RAW, false))


## El texto JSON de una lista (hasta 0.1.15) pasa a Array. Uno vacío queda vacío; uno que no parsea
## se deja como está, para no perder lo que el usuario escribió a mano.
func _migrate_json_list(key: String) -> void:
	var full := PREFIX + key
	if not _editor_settings.has_setting(full) or not _editor_settings.get_setting(full) is String:
		return
	var text := str(_editor_settings.get_setting(full)).strip_edges()
	var data: Variant = JSON.parse_string(text) if not text.is_empty() else []
	if data is Array:
		_editor_settings.set_setting(full, data)


func _declare(key: String, default_value: Variant, type: Variant.Type, hint: PropertyHint = PROPERTY_HINT_NONE, hint_string: String = "") -> void:
	var full := PREFIX + key
	if not _editor_settings.has_setting(full):
		_editor_settings.set_setting(full, default_value)
	_editor_settings.set_initial_value(full, default_value, false)
	_editor_settings.add_property_info({"name": full, "type": type, "hint": hint, "hint_string": hint_string})

