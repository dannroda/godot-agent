@tool
extends RefCounted
## Coordina las sesiones del agente abiertas a la vez en el editor (m7-44) para que no se pisen:
## qué archivos está editando cada una en su turno y cuál tiene el juego.
##
## - Un archivo que una sesión escribe en su turno queda suyo hasta que el turno termina; si otra
##   quiere escribirlo mientras tanto, se le rechaza con el nombre de la que lo tiene.
## - El juego es de la sesión que lo lanzó hasta que se detiene; otra que quiera correrlo espera
##   en cola (hasta un tope) y no puede tocar el juego ajeno con las tools game_*.

const AgentTheme := preload("res://addons/forge_agent/ui/agent_theme.gd")

signal changed

const PermissionPolicy := preload("permission_policy.gd")
const SessionModel := preload("session_model.gd")
const PlaytestState := preload("playtest_state.gd")

## Espera máxima en la cola del juego antes de rechazar.
const GAME_WAIT_S := 90.0
const POLL_S := 0.25

## id de sesión (no vacío) -> nombre visible ("Sesión 2"…), en el orden en que se abrieron.
var _labels: Dictionary = {}
## ruta normalizada -> id de la sesión que la está editando.
var _claims: Dictionary = {}
var _game_owner: String = ""
## Lo que tomó cada sesión mientras estuvo abierta (m11-95), para saber de quién es cada archivo que
## cambió en el turno de otra: id -> {ruta normalizada: msec de la última vez}. Queda al cerrarse la
## sesión, con su nombre en `_written_labels`, porque el turno de otra puede terminar después.
var _written: Dictionary = {}
var _written_labels: Dictionary = {}
## id -> msec de register: ninguna sesión abierta pregunta por lo anterior a eso.
var _registered_at: Dictionary = {}
var now_msec: Callable = func() -> int: return Time.get_ticks_msec()
## Las sesiones que trabajan en una copia aparte (m11-09): godot.sessions lo dice aunque el usuario
## les cambie el nombre (antes solo lo decía el sufijo «(copy)» del nombre por defecto; m12-45).
var _copies: Dictionary = {}  # id -> rama
## Si el juego sigue corriendo; lo reemplazan las pruebas.
var is_game_running: Callable = func() -> bool: return AgentTheme.editor().is_playing_scene()


func register(session: String, label: String) -> void:
	_labels[session] = label
	_registered_at.get_or_add(session, int(now_msec.call()))
	changed.emit()


## `session` trabaja en una copia aparte en la rama `branch`.
func mark_copy(session: String, branch: String) -> void:
	_copies[session] = branch
	changed.emit()


func is_copy(session: String) -> bool:
	return _copies.has(session)


func unregister(session: String) -> void:
	_labels.erase(session)
	_copies.erase(session)
	_registered_at.erase(session)
	release_files(session)
	_prune_written()
	if _game_owner == session:
		_game_owner = ""
	changed.emit()


func sessions() -> PackedStringArray:
	return PackedStringArray(_labels.keys())


func label(session: String) -> String:
	return str(_labels.get(session, session))


## true con más de una sesión abierta: con una sola no hay nada que coordinar.
func is_shared() -> bool:
	return _labels.size() > 1


## Rutas de `paths` que otra sesión está editando: ruta -> id de esa sesión. Las demás quedan de
## `session` hasta que termine su turno; si alguna es ajena, no se toma ninguna.
func claim_files(session: String, paths: PackedStringArray) -> Dictionary:
	var taken: Dictionary = {}
	for path: String in paths:
		var key := normalize(path)
		var owner := str(_claims.get(key, ""))
		if not owner.is_empty() and owner != session and _labels.has(owner):
			taken[path] = owner
	if not taken.is_empty() or not _labels.has(session):
		return taken
	var added := false
	var written: Dictionary = _written.get_or_add(session, {})
	_written_labels[session] = label(session)
	for path: String in paths:
		var key := normalize(path)
		if key.is_empty():
			continue
		written[key] = int(now_msec.call())
		if _claims.get(key) != session:
			_claims[key] = session
			added = true
	if added:
		changed.emit()
	return taken


## El nombre de otra sesión (no `session`) que está editando `path` en su turno, o "". Solo mira: no
## reclama nada (m11-34: rechazar un trozo de un archivo que otra sesión está editando se bloquea).
func holder_label(session: String, path: String) -> String:
	var owner := str(_claims.get(normalize(path), ""))
	if owner.is_empty() or owner == session or not _labels.has(owner):
		return ""
	return label(owner)


## Los archivos que otras sesiones (no `session`) tomaron desde `since_msec`: ruta normalizada -> nombre
## de la sesión (m11-95). Incluye las que ya se cerraron.
func written_by_others(session: String, since_msec: int) -> Dictionary:
	var result: Dictionary = {}
	for other: String in _written:
		if other == session:
			continue
		var written: Dictionary = _written[other]
		for key: String in written:
			if int(written[key]) >= since_msec:
				result[key] = str(_written_labels.get(other, other))
	return result


## Borra lo escrito antes de que se abriera la sesión abierta más vieja: nadie va a preguntar por eso.
func _prune_written() -> void:
	var oldest := -1
	for session: String in _registered_at:
		var at := int(_registered_at[session])
		oldest = at if oldest < 0 else mini(oldest, at)
	for session: String in _written.keys():
		var written: Dictionary = _written[session]
		for key: String in written.keys():
			if oldest < 0 or int(written[key]) < oldest:
				written.erase(key)
		if written.is_empty() and not _labels.has(session):
			_written.erase(session)
			_written_labels.erase(session)


## Archivos que tiene `session`, como rutas normalizadas.
func files_of(session: String) -> PackedStringArray:
	var result: PackedStringArray = []
	for key: String in _claims:
		if _claims[key] == session:
			result.append(key)
	result.sort()
	return result


func release_files(session: String) -> void:
	var released := false
	for key: String in _claims.keys():
		if _claims[key] == session:
			_claims.erase(key)
			released = true
	if released:
		changed.emit()


## Id de la sesión que tiene el juego corriendo, o "".
func game_owner() -> String:
	if not _game_owner.is_empty() and not is_game_running.call():
		_game_owner = ""
		changed.emit()
	return _game_owner


## Espera a que el juego quede libre (o sea de `session`) y lo toma. Devuelve "" si lo tomó o el
## id de la sesión que lo sigue teniendo al vencer `timeout_s`.
func acquire_game(session: String, timeout_s: float = GAME_WAIT_S) -> String:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while true:
		var owner := game_owner()
		if owner.is_empty() or owner == session or not _labels.has(owner):
			_game_owner = session
			changed.emit()
			return ""
		if Time.get_ticks_msec() >= deadline:
			return owner
		await Engine.get_main_loop().create_timer(POLL_S).timeout
	return ""


func release_game(session: String) -> void:
	if _game_owner == session:
		_game_owner = ""
		changed.emit()


## true si otra sesión que no es `except` ya se llama `name` (sin distinguir mayúsculas).
func label_taken(name: String, except: String) -> bool:
	for other: String in _labels:
		if other != except and label(other).to_lower() == name.to_lower():
			return true
	return false


## La sesión que se llama `name`, sin contar `except`, o "".
func find_by_label(name: String, except: String) -> String:
	for id: String in _labels:
		if id != except and label(id).to_lower() == name.to_lower():
			return id
	return ""


## "" si `session` puede escribir `paths` (quedan suyos en el turno); si no, el nombre de la que los
## está editando. Con una sola sesión no hay nada que coordinar.
func claim_label(session: String, paths: PackedStringArray) -> String:
	if not is_shared():
		return ""
	var taken := claim_files(session, paths)
	return "" if taken.is_empty() else label(str(taken.values()[0]))


## Coordinación de una tool godot.* de `caller` (del grupo de permisos `group`): el juego para una
## sesión a la vez (las demás esperan en cola) y los archivos que otra está editando, fuera de
## alcance. "" si puede seguir; si no, el motivo para el agente. `edited_scene` es la escena abierta,
## que cuenta para las tools de escena sin ruta.
func guard_tool(caller: String, tool_name: String, group: String, args: Dictionary, edited_scene: String) -> String:
	if not is_shared():
		return ""
	if tool_name == "run_scene" or tool_name == "run_regressions":  # las regresiones lanzan el juego una y otra vez
		var holder: String = await acquire_game(caller)
		if not holder.is_empty():
			return "The game is in use by «%s»: it launched it and it's still running. Try again when it stops (godot.sessions shows it), or work on something else meanwhile." % label(holder)
		return ""
	if tool_name == "stop_scene" or tool_name == "capture_game_frame" or tool_name in PlaytestState.GAME_TOOLS:
		var owner := game_owner()
		if not owner.is_empty() and owner != caller:
			return "The running game belongs to «%s». Run your own with run_scene when it stops (godot.sessions shows it)." % label(owner)
		return ""
	if not group in [PermissionPolicy.GROUP_EDIT_SCENE, PermissionPolicy.GROUP_EDIT_FILES, PermissionPolicy.GROUP_PROJECT]:
		return ""
	var paths := paths_in_args(args)
	if paths.is_empty() and group == PermissionPolicy.GROUP_EDIT_SCENE and not edited_scene.is_empty():
		paths.append(edited_scene)
	if group == PermissionPolicy.GROUP_PROJECT:
		paths.append("res://project.godot")
	var taken := claim_files(caller, paths)
	if taken.is_empty():
		return ""
	var path: String = taken.keys()[0]
	return "%s is being edited by «%s» in its current turn. Don't touch it until that turn ends: work on something else, or coordinate with godot.session_send (godot.sessions lists who edits what)." % [path, label(str(taken[path]))]


## Lo que ve `caller` de las demás sesiones (godot.sessions). `model_of` es `(id) -> SessionModel`.
func describe(caller: String, model_of: Callable) -> String:
	if not is_shared():
		return "There is only one agent session open: yours."
	var lines: PackedStringArray = ["You are «%s». Other agent sessions open in this editor:" % label(caller)]
	for id: String in _labels:
		if id == caller:
			continue
		var model: SessionModel = model_of.call(id)
		var state := "working" if model.is_busy() else ("idle" if model.state == SessionModel.SessionState.READY else "not connected")
		var mode_name: String = SessionModel.HARNESS_MODE_LABELS[model.harness_mode]
		if not model.project_mode.is_empty():
			mode_name = "%s (project mode based on %s)" % [model.project_mode.name, mode_name]
		var line := "- «%s» · %s mode · %s" % [label(id), mode_name, state]
		if _copies.has(id):
			line += " · in a separate copy of the project (branch %s)" % _copies[id]
		if not model.title.strip_edges().is_empty():
			line += " · on: " + model.title.strip_edges()
		var files := files_of(id)
		if not files.is_empty():
			line += "\n  editing: " + ", ".join(Array(files).map(func(path: String) -> String: return ProjectSettings.localize_path(path)))
		lines.append(line)
	lines.append("Game: " + ("not running" if _game_owner.is_empty() else "running for «%s»" % label(_game_owner)))
	var mine := files_of(caller)
	if not mine.is_empty():
		lines.append("Files you hold in this turn: " + ", ".join(Array(mine).map(func(path: String) -> String: return ProjectSettings.localize_path(path))))
	return "\n".join(lines)


## Rutas res:// en los argumentos de una tool (los de primer nivel y los de listas, como `paths`).
static func paths_in_args(args: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = []
	for key: Variant in args:
		var values: Array = args[key] if args[key] is Array else [args[key]]
		for value: Variant in values:
			if value is String and str(value).begins_with("res://") and not str(value) in result:
				result.append(str(value))
	return result


## Clave de una ruta: res:// y absolutas del proyecto valen lo mismo.
static func normalize(path: String) -> String:
	if path.is_empty():
		return ""
	if path.begins_with("res://"):
		return ProjectSettings.globalize_path(path).simplify_path()
	return path.simplify_path()
