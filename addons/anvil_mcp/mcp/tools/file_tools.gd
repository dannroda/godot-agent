@tool
extends RefCounted
## Archivos del proyecto con las referencias al día (m4-10), grupo edit_files: move_file,
## copy_file y delete_file. Reemplazan a mv, cp y rm, que el harness rechaza dentro del proyecto
## (D48): un mv deja escenas con rutas viejas y un rm las rompe sin aviso.
## - Mover: lleva el `.uid` y el `.import`, mantiene el uid y reescribe `res://viejo` → `res://nuevo`
##   en escenas, recursos, scripts, shaders y project.godot.
## - Copiar: la copia es otro recurso (uid nuevo); también trae archivos de afuera del proyecto.
## - Borrar: se niega si algo lo referencia o si es una escena abierta; va a la papelera si se puede.

const EditorAccess := preload("../editor_access.gd")

const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const WriteTargets := preload("../write_targets.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const ProtectedPaths := preload("res://addons/forge_anvil_common/core/protected_paths.gd")

## Archivos de texto donde se buscan y reescriben referencias.
const TEXT_EXTENSIONS: PackedStringArray = ["tscn", "tres", "gd", "gdshader", "gdshaderinc", "godot", "cfg", "json", "cs", "gdextension"]
const SIDECARS: PackedStringArray = ["uid", "import"]
const REFERENCE_LIST_LIMIT := 20
const PROTECTED: PackedStringArray = ProtectedPaths.PROTECTED
## Ruta relativa de un script: `preload("…")`, `load("…")`, `extends "…"`.
const RELATIVE_PATTERN := "(?:\\b(?:preload|load|ResourceLoader\\.load|ResourceLoader\\.exists)\\s*\\(\\s*|\\bextends\\s+)[\"']([^\"'\\n]+)[\"']"
## Ruta de recurso entre comillas: "res://…" o "uid://…".
const NAMED_PATTERN := "[\"']((?:res|uid)://[^\"'\\n]+)[\"']"

## Callable(abs_path: String): un archivo del proyecto cambió en disco (para que el editor lo tome).
var on_file_written: Callable
## Callable(abs_path: String) -> Variant: texto del buffer si está abierto con cambios sin guardar.
var unsaved_buffer: Callable


func tools() -> Array:
	var files := ToolGroups.GROUP_EDIT_FILES
	var copy := McpTool.create("copy_file", files,
		"Copies a file or folder into the project as a new resource (new uid). `from` can be res:// or an absolute path outside the project (to bring in downloaded assets); the editor imports it.",
		{"from": {"type": "string"}, "to": {"type": "string"}},
		["from", "to"], _copy_file) as McpTool
	# Traer algo de fuera del proyecto lee cualquier archivo de la máquina: pide como un comando de
	# shell (en Auto, pregunta), no como editar archivos (revisión de seguridad, M11).
	copy.group_resolver = func(args: Dictionary) -> String:
		var raw := str(args.get("from", "")).strip_edges()
		if not raw.begins_with("res://"):
			return ToolGroups.GROUP_SHELL
		return files if ProtectedPaths.validate_res_read(raw).error.is_empty() else ToolGroups.GROUP_SHELL
	return WriteTargets.declare([
		McpTool.create("move_file", files,
			"Moves or renames a file or folder inside the project, like the editor's FileSystem dock: keeps the uid, moves the .uid/.import companions and rewrites every res:// reference in scenes, resources, scripts, shaders and project.godot, and the relative paths of scripts (preload, load, extends). If a file cannot be updated, the result says PARTIAL and lists it. Use it instead of mv (the harness rejects mv/cp/rm on project files). Not undoable from the editor.",
			{"from": {"type": "string"}, "to": {"type": "string", "description": "New res:// path (for a folder, the new folder path)"}},
			["from", "to"], _move_file),
		copy,
		McpTool.create("delete_file", files,
			"Deletes a file or folder of the project (to the system trash when possible), with its .uid/.import. Refuses if another file still references it (and lists them) or if it is an open scene: fix those references first.",
			{"path": {"type": "string"}},
			["path"], _delete_file),
	], {
		"copy_file": func(args: Dictionary) -> PackedStringArray: return WriteTargets.keys(args, ["to"]),
		"move_file": func(args: Dictionary) -> PackedStringArray: return WriteTargets.keys(args, ["from", "to"]),
		"delete_file": func(args: Dictionary) -> PackedStringArray: return WriteTargets.keys(args, ["path"]),
	})


# --- tools ---------------------------------------------------------------------------------------

func _move_file(args: Dictionary) -> Dictionary:
	var from := _normalize(str(args.from))
	var to := _normalize(str(args.to))
	var invalid := _check_target(from, true)
	if invalid.is_empty():
		invalid = _check_target(to, false)
	if not invalid.is_empty():
		return McpTool.error(invalid)
	var is_dir := DirAccess.dir_exists_absolute(from)
	if is_dir and (to + "/").begins_with(from + "/"):
		return McpTool.error("Cannot move a folder inside itself.")
	var open := _open_scenes_in(from, is_dir)
	if not open.is_empty():
		return McpTool.error("%s is open in the editor: close the scene first (%s)." % [from, ", ".join(open)])
	var moved := _resource_files(from, is_dir)
	var uids := {}
	for path: String in moved:
		var id := ResourceLoader.get_resource_uid(path)
		if id != ResourceUID.INVALID_ID:
			uids[path] = id
	var replacements := {from + "/": to + "/"} if is_dir else {from: to}
	# Sin saltear nada: los archivos de una carpeta movida que se nombran entre sí también cambian.
	var rewrites := referencing_files(replacements, [], [], {})
	# Rutas relativas de los scripts (preload("enemy.tscn")): se calculan con las carpetas de antes.
	var relative := relative_rewrites(project_text_files(), from, to, is_dir)
	var warnings := _unsaved_warnings(rewrites.keys() + relative.keys())
	# Mover en disco: la carpeta entera o el archivo con sus compañeros.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(to.get_base_dir()))
	var error := DirAccess.rename_absolute(ProjectSettings.globalize_path(from), ProjectSettings.globalize_path(to))
	if error != OK:
		return McpTool.error("Could not move %s: %s. Nothing changed: it is safe to retry." % [from, error_string(error)])
	var failed: PackedStringArray = []
	if not is_dir:
		for sidecar: String in SIDECARS:
			if FileAccess.file_exists(from + "." + sidecar):
				if DirAccess.rename_absolute(ProjectSettings.globalize_path(from + "." + sidecar), ProjectSettings.globalize_path(to + "." + sidecar)) != OK:
					failed.append(from + "." + sidecar)
	# Las referencias: archivos que apuntaban a lo movido, y los .import de lo movido.
	var changed: PackedStringArray = []
	for path: String in rewrites:
		var target := _moved_path(path, from, to, is_dir)
		var result := _rewrite(target, replacements)
		if result == OK:
			changed.append(target)
		elif result != ERR_ALREADY_EXISTS:
			failed.append(target)
	var relative_changed: PackedStringArray = []
	for path: String in relative:
		var target := _moved_path(path, from, to, is_dir)
		var result := _rewrite_literals(target, relative[path])
		if result == OK:
			relative_changed.append(target)
		elif result != ERR_ALREADY_EXISTS:
			failed.append(target)
	for path: String in moved:
		var new_path := _moved_path(path, from, to, is_dir)
		if FileAccess.file_exists(new_path + ".import") and _rewrite(new_path + ".import", replacements) not in [OK, ERR_ALREADY_EXISTS]:
			failed.append(new_path + ".import")
		if uids.has(path):
			ResourceUID.set_id(uids[path], new_path)
		if ResourceLoader.has_cached(path):
			var cached := ResourceLoader.load(path)
			if cached:
				cached.take_over_path(new_path)
	_refresh(changed + relative_changed)
	var lines: PackedStringArray = ["Moved %s → %s (%d file%s, uids kept)." % [from, to, moved.size(), "" if moved.size() == 1 else "s"]]
	if changed.is_empty() and relative_changed.is_empty():
		lines.append("No other file referenced it.")
	if not changed.is_empty():
		lines.append("Updated references in %d file(s): %s" % [changed.size(), ", ".join(changed.slice(0, REFERENCE_LIST_LIMIT))])
	if not relative_changed.is_empty():
		lines.append("Updated relative paths (preload, load, extends) in %d script(s): %s" % [relative_changed.size(), ", ".join(relative_changed.slice(0, REFERENCE_LIST_LIMIT))])
	lines.append_array(warnings)
	if from.get_extension() == "cs" and from.get_file().get_basename() != to.get_file().get_basename():
		lines.append("C#: the class inside must be named like the file. Rename the class to %s in %s too, and check with validate_scripts." % [to.get_file().get_basename(), to])
	if not failed.is_empty():
		lines.append("PARTIAL: the move is done, but these could not be written and still point to the old path: %s. Fix them by hand (do not retry the move)." % ", ".join(failed))
	return McpTool.text("\n".join(lines))


func _copy_file(args: Dictionary) -> Dictionary:
	var raw_from := str(args.from)
	var from := raw_from
	if raw_from.strip_edges().begins_with("res://"):
		var read_check := ProtectedPaths.validate_res_read(raw_from)
		if not read_check.error.is_empty():
			return McpTool.error(read_check.error)
		from = read_check.path
	var to := _normalize(str(args.to))
	var invalid := _check_target(to, false)
	if not invalid.is_empty():
		return McpTool.error(invalid)
	var source := ProjectSettings.globalize_path(from) if from.begins_with("res://") else from
	var is_dir := DirAccess.dir_exists_absolute(source)
	if not is_dir and not FileAccess.file_exists(source):
		return McpTool.error("%s does not exist." % raw_from)
	if from.begins_with("res://") and is_dir and (to + "/").begins_with(from + "/"):
		return McpTool.error("Cannot copy a folder inside itself.")
	var copied: PackedStringArray = []
	var error := _copy_recursive(source, ProjectSettings.globalize_path(to), is_dir, copied)
	if error != OK:
		return McpTool.error("Could not copy %s: %s." % [raw_from, error_string(error)])
	_refresh(PackedStringArray())
	var external := "" if from.begins_with("res://") else " from outside the project (the editor imports it)"
	return McpTool.text("Copied %s → %s%s: %d file(s), each a new resource with its own uid." % [raw_from, to, external, copied.size()])


func _delete_file(args: Dictionary) -> Dictionary:
	var path := _normalize(str(args.path))
	var invalid := _check_target(path, true)
	if not invalid.is_empty():
		return McpTool.error(invalid)
	var is_dir := DirAccess.dir_exists_absolute(path)
	var open := _open_scenes_in(path, is_dir)
	if not open.is_empty():
		return McpTool.error("%s is open in the editor (%s): close it first." % [path, ", ".join(open)])
	var deleted := _resource_files(path, is_dir)
	var users := references_to(path, {})
	if not users.is_empty():
		var lines: PackedStringArray = ["Not deleted: %d file(s) still reference %s and would break:" % [users.size(), path]]
		for user: String in users.keys().slice(0, REFERENCE_LIST_LIMIT):
			lines.append("- %s (line %s)" % [user, ", ".join(users[user])])
		lines.append("Remove or change those references first (or move_file it instead).")
		return McpTool.error("\n".join(lines))
	var targets: PackedStringArray = [path]
	if not is_dir:
		for sidecar: String in SIDECARS:
			if FileAccess.file_exists(path + "." + sidecar):
				targets.append(path + "." + sidecar)
	var trashed := true
	for target: String in targets:
		var absolute := ProjectSettings.globalize_path(target)
		if OS.move_to_trash(absolute) != OK:
			trashed = false
			var error := _remove_recursive(absolute) if DirAccess.dir_exists_absolute(absolute) else DirAccess.remove_absolute(absolute)
			if error != OK:
				return McpTool.error("Could not delete %s: %s." % [target, error_string(error)])
	_refresh(PackedStringArray())
	return McpTool.text("Deleted %s (%d file%s)%s. Nothing referenced it." % [path, deleted.size(), "" if deleted.size() == 1 else "s", " to the system trash" if trashed else ""])


# --- referencias ---------------------------------------------------------------------------------

## Quién nombra `path` (un archivo o una carpeta): los archivos de texto del proyecto con su ruta
## res:// o el uid de alguno de sus archivos, y los scripts con una ruta relativa (preload, load,
## extends) que apunta ahí. Lo que está adentro de `path` (y sus .uid/.import) no cuenta. delete_file
## se niega con esto y la tool dependencies (m11-78) lo muestra. path -> [líneas]. `cache`: ver
## referencing_files.
static func references_to(path: String, cache: Dictionary) -> Dictionary:
	var is_dir := DirAccess.dir_exists_absolute(path)
	var uid_texts: PackedStringArray = []
	for file: String in _resource_files(path, is_dir):
		var id := ResourceLoader.get_resource_uid(file)
		if id != ResourceUID.INVALID_ID:
			uid_texts.append(ResourceUID.id_to_text(id))
	var skip := PackedStringArray([path])
	var result := referencing_files({path + "/": ""} if is_dir else {path: ""}, uid_texts, skip, cache)
	for script: String in _cached_files(cache):
		if script.get_extension() != "gd" or _skipped(script, skip):
			continue
		for found: Dictionary in relative_references(script, _cached_text(cache, script)):
			var target: String = found.target
			if target != path and not (is_dir and target.begins_with(path + "/")):
				continue
			var lines: PackedStringArray = result.get(script, PackedStringArray())
			if not str(found.line) in lines:
				lines.append(str(found.line))
			result[script] = lines
	return result


## Archivos de texto del proyecto que nombran alguna clave de `replacements` (ruta exacta, o prefijo
## si termina en "/") o alguno de `uid_texts`. Saltea lo que está bajo `skip`. path -> [líneas].
## `cache` guarda la lista de archivos y sus textos entre llamadas ({} para no guardar nada afuera):
## dependencies pregunta por varios archivos seguidos.
static func referencing_files(replacements: Dictionary, uid_texts: PackedStringArray, skip: PackedStringArray, cache: Dictionary) -> Dictionary:
	var patterns: Array[RegEx] = []
	for old: String in replacements:
		patterns.append(_path_regex(old))
	for uid_text: String in uid_texts:
		patterns.append(RegEx.create_from_string(_escape(uid_text) + "(?![a-z0-9])"))
	var result := {}
	for file: String in _cached_files(cache):
		if _skipped(file, skip):
			continue
		var text := _cached_text(cache, file)
		var lines: PackedStringArray = []
		for regex: RegEx in patterns:
			for found: RegExMatch in regex.search_all(text):
				var line := str(line_at(text, found.get_start()))
				if not line in lines:
					lines.append(line)
		if not lines.is_empty():
			result[file] = lines
	return result


## Lo que nombra un script, un shader o un C#: las rutas res:// y uid:// entre comillas (sin el
## `::sub-recurso`, los uid ya resueltos) y, en un script, sus rutas relativas. Para lo que
## ResourceLoader.get_dependencies no ve: a un .gd le da [] aunque tenga preloads.
static func named_paths(file: String, text: String) -> PackedStringArray:
	var result: PackedStringArray = []
	for found: RegExMatch in RegEx.create_from_string(NAMED_PATTERN).search_all(text):
		var named := found.get_string(1).get_slice("::", 0)
		if named.begins_with("uid://"):
			var id := ResourceUID.text_to_id(named)
			named = ResourceUID.get_id_path(id) if id != ResourceUID.INVALID_ID and ResourceUID.has_id(id) else ""
		if not named.is_empty() and named != file and not named in result:
			result.append(named)
	if file.get_extension() == "gd":
		for found: Dictionary in relative_references(file, text):
			if found.target != file and not found.target in result:
				result.append(found.target)
	return result


## Las rutas relativas de un script (preload, load, ResourceLoader.load/exists, extends "…"): una
## entrada por aparición, {literal, target (res://), line}.
static func relative_references(script: String, text: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for found: RegExMatch in RegEx.create_from_string(RELATIVE_PATTERN).search_all(text):
		var literal := found.get_string(1)
		if literal.begins_with("res://") or literal.begins_with("uid://") or literal.begins_with("/"):
			continue
		result.append({"literal": literal, "target": script.get_base_dir().path_join(literal).simplify_path(), "line": line_at(text, found.get_start(1))})
	return result


## Línea (desde 1) de una posición del texto. String.count con `to` 0 cuenta hasta el final: la
## posición 0 va aparte.
static func line_at(text: String, offset: int) -> int:
	return 1 if offset <= 0 else text.count("\n", 0, offset) + 1


static func _skipped(file: String, skip: PackedStringArray) -> bool:
	for prefix: String in skip:
		if file == prefix or file.begins_with(prefix + "/") or file.begins_with(prefix + "."):
			return true
	return false


static func _cached_files(cache: Dictionary) -> PackedStringArray:
	if not cache.has("files"):
		cache["files"] = project_text_files()
	return cache["files"]


static func _cached_text(cache: Dictionary, file: String) -> String:
	var texts: Dictionary = cache.get_or_add("texts", {})
	if not texts.has(file):
		texts[file] = FileAccess.get_file_as_string(file)
	return texts[file]


## Reemplaza en el archivo las rutas viejas por las nuevas: OK si cambió, ERR_ALREADY_EXISTS si no
## había nada que cambiar, otro error si no se pudo escribir.
func _rewrite(path: String, replacements: Dictionary) -> Error:
	var text := FileAccess.get_file_as_string(path)
	var updated := text
	for old: String in replacements:
		updated = _path_regex(old).sub(updated, _escape_replacement(replacements[old]), true)
	return _store_if_changed(path, text, updated)


## Cambia literales de ruta relativa de un script: `{viejo: nuevo}`, solo dentro de comillas.
static func _rewrite_literals(path: String, literals: Dictionary) -> Error:
	var text := FileAccess.get_file_as_string(path)
	var updated := text
	for old: String in literals:
		for quote: String in ["\"", "'"]:
			updated = updated.replace(quote + old + quote, quote + str(literals[old]) + quote)
	return _store_if_changed(path, text, updated)


static func _store_if_changed(path: String, text: String, updated: String) -> Error:
	if updated == text:
		return ERR_ALREADY_EXISTS
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(updated)
	file.close()
	return OK


## Rutas relativas de los scripts que dejan de apuntar a lo mismo al mover `from` a `to`: el script se
## mueve, o lo que nombra con `preload`, `load` o `extends "…"`. `{script (ruta de antes): {literal
## viejo: literal nuevo}}`, calculado con las carpetas de antes de mover.
static func relative_rewrites(files: PackedStringArray, from: String, to: String, is_dir: bool) -> Dictionary:
	var result := {}
	for script: String in files:
		if script.get_extension() != "gd":
			continue
		var literals := {}
		for found: Dictionary in relative_references(script, FileAccess.get_file_as_string(script)):
			var literal: String = found.literal
			if literals.has(literal):
				continue
			var target: String = found.target
			var new_script := _moved_path(script, from, to, is_dir)
			var new_target := _moved_path(target, from, to, is_dir)
			if new_script == script and new_target == target:
				continue
			var updated := relative_path(new_script.get_base_dir(), new_target)
			if updated != literal:
				literals[literal] = updated
		if not literals.is_empty():
			result[script] = literals
	return result


## `target` (res://) visto desde la carpeta `dir` (res://): "enemy.tscn", "../ui/hud.tscn".
static func relative_path(dir: String, target: String) -> String:
	var dir_parts := Array(dir.trim_prefix("res://").split("/", false))
	var target_parts := Array(target.trim_prefix("res://").split("/", false))
	var common := 0
	while common < dir_parts.size() and common < target_parts.size() - 1 and dir_parts[common] == target_parts[common]:
		common += 1
	var parts: PackedStringArray = []
	for i in dir_parts.size() - common:
		parts.append("..")
	for part: Variant in target_parts.slice(common):
		parts.append(str(part))
	return "/".join(parts)


## Una ruta exacta termina donde termina el string (comillas, espacio, `::` de sub-recurso…); un
## prefijo de carpeta ("res://a/") matchea cualquier cosa debajo.
static func _path_regex(old: String) -> RegEx:
	if old.ends_with("/"):
		return RegEx.create_from_string(_escape(old))
	return RegEx.create_from_string(_escape(old) + "(?=[\"'\\s)\\],:]|$)")


static func _escape(text: String) -> String:
	var escaped := ""
	for character: String in text:
		escaped += "\\" + character if character in ".^$*+?()[]{}|\\/" else character
	return escaped


static func _escape_replacement(text: String) -> String:
	return text.replace("$", "$$")


## Archivos de texto del proyecto (sin carpetas ocultas, con .gdignore ni el addon del harness).
static func project_text_files() -> PackedStringArray:
	var result: PackedStringArray = []
	_collect("res://", result, true)
	return result


static func _collect(dir: String, result: PackedStringArray, text_only: bool) -> void:
	if FileAccess.file_exists(dir.path_join(".gdignore")) and dir != "res://":
		return
	for file: String in DirAccess.get_files_at(dir):
		if not text_only or file.get_extension().to_lower() in TEXT_EXTENSIONS:
			result.append(dir.path_join(file))
	for sub: String in DirAccess.get_directories_at(dir):
		if not sub.begins_with(".") and not ProtectedPaths.is_protected(dir.path_join(sub)):
			_collect(dir.path_join(sub), result, text_only)


# --- internos ------------------------------------------------------------------------------------

static func _normalize(path: String) -> String:
	var clean := path.strip_edges().simplify_path()
	if not clean.begins_with("res://"):
		clean = "res://" + clean.trim_prefix("/") if not clean.begins_with("/") else clean
	return clean.trim_suffix("/")


## "" si la ruta sirve (`must_exist`: tiene que existir; si no, no tiene que existir).
func _check_target(path: String, must_exist: bool) -> String:
	if not path.begins_with("res://") or path == "res://":
		return "%s must be a res:// path inside the project." % path
	if ProtectedPaths.is_protected(path):
		return "%s is managed by the editor or the harness: it is not moved, copied over or deleted." % path
	var exists := FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)
	if must_exist and not exists:
		return "%s does not exist." % path
	if not must_exist and exists:
		return "%s already exists: it is not overwritten." % path
	if path.get_extension() in SIDECARS:
		return "%s is a .uid/.import companion: move or delete the file it belongs to." % path
	# Una carpeta del proyecto que es un enlace a otro lado o apunta a una protegida no sirve.
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var norm := ProtectedPaths.normalize_relative(path, root)
	if not norm.error.is_empty():
		return norm.error
	var write_err := ProtectedPaths.write_error(str(norm.rel), root)
	if not write_err.is_empty():
		return write_err
	return ""


## Archivos que son recursos (sin compañeros) de una ruta: el archivo o todo lo de la carpeta.
static func _resource_files(path: String, is_dir: bool) -> PackedStringArray:
	if not is_dir:
		return PackedStringArray([path])
	var all: PackedStringArray = []
	_collect(path, all, false)
	var result: PackedStringArray = []
	for file: String in all:
		if not file.get_extension() in SIDECARS:
			result.append(file)
	return result


static func _open_scenes_in(path: String, is_dir: bool) -> PackedStringArray:
	var result: PackedStringArray = []
	for scene: String in EditorAccess.editor().get_open_scenes():
		if scene == path or (is_dir and scene.begins_with(path + "/")):
			result.append(scene)
	return result


static func _moved_path(path: String, from: String, to: String, is_dir: bool) -> String:
	if path == from:
		return to
	if is_dir and path.begins_with(from + "/"):
		return to + path.substr(from.length())
	return path


func _unsaved_warnings(paths: Array) -> PackedStringArray:
	var warnings: PackedStringArray = []
	if not unsaved_buffer.is_valid():
		return warnings
	for path: String in paths:
		if unsaved_buffer.call(ProjectSettings.globalize_path(path)) != null:
			warnings.append("Warning: %s has unsaved changes in the editor; the user will be asked which version to keep." % path)
	return warnings


func _copy_recursive(source: String, target: String, is_dir: bool, copied: PackedStringArray) -> Error:
	if not is_dir:
		if source.get_extension() in SIDECARS:
			return OK
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var error := DirAccess.copy_absolute(source, target)
		if error == OK:
			_renew_uid(target)
			copied.append(target)
		return error
	DirAccess.make_dir_recursive_absolute(target)
	for file: String in DirAccess.get_files_at(source):
		var error := _copy_recursive(source.path_join(file), target.path_join(file), false, copied)
		if error != OK:
			return error
	for sub: String in DirAccess.get_directories_at(source):
		if not sub.begins_with("."):
			var error := _copy_recursive(source.path_join(sub), target.path_join(sub), true, copied)
			if error != OK:
				return error
	return OK


## Una escena o recurso de texto copiado trae el uid del original en la cabecera: se cambia por uno
## nuevo para que sean dos recursos distintos.
static func _renew_uid(absolute: String) -> void:
	if not absolute.get_extension() in ["tscn", "tres"]:
		return
	var text := FileAccess.get_file_as_string(absolute)
	var header_end := text.find("\n")
	var header := text.substr(0, header_end if header_end >= 0 else text.length())
	var uid := RegEx.create_from_string(" uid=\"uid://[a-z0-9]+\"")
	if uid.search(header) == null:
		return
	var fresh := " uid=\"%s\"" % ResourceUID.id_to_text(ResourceUID.create_id())
	var file := FileAccess.open(absolute, FileAccess.WRITE)
	file.store_string(uid.sub(header, fresh) + text.substr(header.length()))
	file.close()


static func _remove_recursive(absolute: String) -> Error:
	for file: String in DirAccess.get_files_at(absolute):
		var error := DirAccess.remove_absolute(absolute.path_join(file))
		if error != OK:
			return error
	for sub: String in DirAccess.get_directories_at(absolute):
		var error := _remove_recursive(absolute.path_join(sub))
		if error != OK:
			return error
	return DirAccess.remove_absolute(absolute)


func _refresh(changed: PackedStringArray) -> void:
	if on_file_written.is_valid():
		for path: String in changed:
			on_file_written.call(ProjectSettings.globalize_path(path))
	EditorAccess.editor().get_resource_filesystem().scan()
