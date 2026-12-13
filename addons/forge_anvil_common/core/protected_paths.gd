@tool
extends RefCounted
## Rutas del proyecto que el agente no escribe con las tools de archivos (D48, m4-10) ni con
## install_extension (m19-05): project.godot, las carpetas del harness y .godot/. Una sola lista para
## las dos. En Windows y macOS el sistema de archivos no distingue mayúsculas: `Addons/Godot_Agent`
## es la misma carpeta, así que la comparación tampoco.

## Las carpetas del harness: ForgeAgent (el agente), AnvilMcp (el server MCP) y su librería común.
const HARNESS_ADDONS: PackedStringArray = ["res://addons/forge_agent", "res://addons/anvil_mcp", "res://addons/forge_anvil_common"]
const PROTECTED: PackedStringArray = ["res://project.godot", "res://addons/forge_agent", "res://addons/anvil_mcp", "res://addons/forge_anvil_common", "res://.godot"]


## Si `path` (res://) está en una de las carpetas del harness.
static func in_harness(path: String) -> bool:
	return Array(HARNESS_ADDONS).any(func(dir: String) -> bool: return path == dir or path.begins_with(dir + "/"))
## Enlaces simbólicos seguidos al resolver una ruta; más que esto es un ciclo.
const MAX_LINK_HOPS := 16


static func case_insensitive() -> bool:
	return OS.get_name() in ["Windows", "macOS"]


## Si `res_path` (res://, ya normalizada) es una de las protegidas o está adentro.
static func is_protected(res_path: String, ignore_case: bool = case_insensitive()) -> bool:
	var path := res_path.to_lower() if ignore_case else res_path
	for protected: String in PROTECTED:
		var guarded := protected.to_lower() if ignore_case else protected
		if path == guarded or path.begins_with(guarded + "/"):
			return true
	return false


## Una ruta relativa a la raíz del proyecto, como la escribió alguien («res:///addons//x/»,
## «addons\\x»): sin res://, con barras normales, simplificada y sin barras al principio ni al final.
## Una ruta absoluta («/home/…/juego/x», «C:/…») vale solo si está bajo `root` (la carpeta del
## proyecto, absoluta) y se convierte; sin `root`, ninguna (m19-06: antes «/tmp/x» pasaba a
## res://tmp/x). «/x» no es sinónimo de res://x: file_tools tampoco lo toma así. Devuelve
## `{rel, error}`: error si sale del proyecto (`..`, una ruta absoluta de otro lado).
static func normalize_relative(path: String, root: String = "", ignore_case: bool = case_insensitive()) -> Dictionary:
	var clean := path.strip_edges().replace("\\", "/")
	if clean.begins_with("res://"):
		clean = clean.trim_prefix("res://")
	elif clean.begins_with("/") or (clean.length() >= 2 and clean[1] == ":"):
		var base := root.replace("\\", "/").simplify_path().trim_suffix("/")
		var absolute := clean.simplify_path()
		var compare := absolute.to_lower() if ignore_case else absolute
		var against := base.to_lower() if ignore_case else base
		if base.is_empty() or not (compare == against or compare.begins_with(against + "/")):
			return {"rel": "", "error": "%s is outside the project (an absolute path must be inside %s)." % [path, base if not base.is_empty() else "the project folder"]}
		clean = absolute.substr(base.length())
	while clean.begins_with("/"):
		clean = clean.substr(1)
	clean = clean.simplify_path()
	while clean.begins_with("/"):
		clean = clean.substr(1)
	clean = clean.trim_suffix("/")
	if clean == ".":
		clean = ""
	if clean == ".." or clean.begins_with("../") or clean.contains("/../"):
		return {"rel": "", "error": "%s is outside the project." % path}
	return {"rel": clean, "error": ""}


## Por qué no se puede escribir `rel` (relativa a `root`, ya normalizada), o "": protegida, en una
## carpeta oculta (Godot no la escanea: .godot, .git) o, por un enlace simbólico, fuera del proyecto o
## dentro de una protegida. `root` es la carpeta del proyecto, absoluta.
static func write_error(rel: String, root: String, ignore_case: bool = case_insensitive()) -> String:
	if is_protected("res://" + rel, ignore_case):
		return "res://%s is protected (project.godot, .godot/ and addons/forge_agent/ are never written)" % rel
	if _hidden(rel):
		return "res://%s is in a hidden folder, which Godot doesn't scan" % rel
	var real_root := resolve_links(root)
	var real := resolve_links(root.path_join(rel))
	if real_root.is_empty() or real.is_empty():
		return "res://%s goes through a loop of symbolic links (or more than %d in a row)" % [rel, MAX_LINK_HOPS]
	var inside := real.to_lower().begins_with(real_root.to_lower() + "/") if ignore_case else real.begins_with(real_root + "/")
	if not inside:
		return "res://%s leads outside the project through a symbolic link (%s)" % [rel, real]
	var real_rel := real.substr(real_root.length() + 1)
	if real_rel != rel and (is_protected("res://" + real_rel, ignore_case) or _hidden(real_rel)):
		return "res://%s leads to res://%s through a symbolic link" % [rel, real_rel]
	return ""


## `path` (absoluta) con los enlaces simbólicos resueltos, carpeta por carpeta; lo que no existe queda
## como está. "" si hay más de MAX_LINK_HOPS saltos: un ciclo (m19-06: antes quedaba la ruta a medio
## resolver, se aceptaba y después fallaba el mkdir).
static func resolve_links(path: String, depth: int = 0) -> String:
	var clean := path.simplify_path()
	var parts := clean.split("/", false)
	var current := "/" if clean.begins_with("/") else ""
	for i: int in parts.size():
		var next := current.path_join(parts[i]) if not current.is_empty() else parts[i]
		var base := next.get_base_dir()
		var dir := DirAccess.open(base) if not base.is_empty() else null
		if dir != null and dir.is_link(parts[i]):
			if depth >= MAX_LINK_HOPS:
				return ""
			var target := dir.read_link(parts[i])
			var linked := target if target.is_absolute_path() else base.path_join(target)
			var rest := "/".join(parts.slice(i + 1))
			return resolve_links(linked.path_join(rest) if not rest.is_empty() else linked, depth + 1)
		current = next
	return current


static func _hidden(rel: String) -> bool:
	for part: String in rel.split("/", false):
		if part.begins_with("."):
			return true
	return false


static func _validate_res_base(path: String) -> Dictionary:
	var raw := path.strip_edges()
	if not raw.begins_with("res://"):
		return {"rel": "", "root": "", "error": "`%s` must be a res:// path inside the project." % path}
	var root := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var norm := normalize_relative(raw, root)
	if not norm.error.is_empty():
		return {"rel": "", "root": "", "error": norm.error}
	var rel: String = norm.rel
	if rel.is_empty():
		return {"rel": "", "root": "", "error": "`%s` must be a file path inside the project." % path}
	return {"rel": rel, "root": root, "error": ""}


## Valida una ruta `res://` para lectura dentro del proyecto (sin `..`, sin links que salgan).
## Devuelve `{path, error}` con `path` normalizada (`res://...`).
static func validate_res_read(path: String) -> Dictionary:
	var base := _validate_res_base(path)
	if not base.error.is_empty():
		return {"path": "", "error": base.error}
	var rel: String = base.rel
	var root: String = base.root
	var real_root := resolve_links(root)
	var real := resolve_links(root.path_join(rel))
	if real_root.is_empty() or real.is_empty():
		return {"path": "", "error": "res://%s goes through a loop of symbolic links." % rel}
	var ignore := case_insensitive()
	var inside := real.to_lower().begins_with(real_root.to_lower() + "/") if ignore else real.begins_with(real_root + "/")
	if not inside:
		return {"path": "", "error": "res://%s leads outside the project through a symbolic link." % rel}
	return {"path": "res://" + rel, "error": ""}


## Valida una ruta `res://` para escritura dentro del proyecto (protegidas, ocultas, `..`, links).
## Devuelve `{path, error}` con `path` normalizada (`res://...`).
static func validate_res_write(path: String) -> Dictionary:
	var base := _validate_res_base(path)
	if not base.error.is_empty():
		return {"path": "", "error": base.error}
	var err := write_error(str(base.rel), str(base.root))
	if not err.is_empty():
		return {"path": "", "error": err}
	return {"path": "res://" + str(base.rel), "error": ""}
