@tool
extends Node
## Actualizaciones del addon (m7-38): busca el último release en GitHub, baja su zip, lo extrae en
## user:// y reemplaza addons/forge_agent y addons/forge_anvil_common, y addons/anvil_mcp si está (con el
## zip de AnvilMcp del mismo release, D63). Después el editor se reinicia (lo hace el plugin). La
## config del proyecto (project_config.tres) no viene en el zip y queda; si system_prompt.md o
## quota_patterns.txt cambian, la copia anterior se guarda aparte. En una copia de desarrollo (el
## addon es un symlink o está el plugin de dev) no se ofrece: ahí se actualiza con git.

const AddonVersion := preload("addon_version.gd")
const AcpRegistry := preload("acp_registry.gd")

const REPO := "dannroda/godot-agent"
const API_RELEASES := "https://api.github.com/repos/%s/releases"
const ADDON_DIR := "res://addons/forge_agent"
## Los zips de cada release (m13-33): el del agente trae su carpeta y la librería común; el de AnvilMcp, la suya.
const AGENT_ZIP_PREFIX := "godot-agent-harness-"
const ANVIL_ZIP_PREFIX := "anvil-mcp-"
const AGENT_FOLDERS: PackedStringArray = ["forge_agent", "forge_anvil_common"]
const ANVIL_FOLDER := "anvil_mcp"
const STAGE_DIR := "user://godot_agent/update"
## Archivos de config que el usuario puede haber editado: si el release trae otra versión, la vieja
## se copia a la carpeta de respaldo antes de pisarla.
const USER_EDITABLE: PackedStringArray = ["config/system_prompt.md", "config/quota_patterns.txt"]
## Nunca se borran ni se pisan.
const KEEP: PackedStringArray = ["config/project_config.tres"]
## Lo que la versión nueva ya no trae se borra solo si es de estos tipos (lo que trae el release):
## un archivo que el usuario agregó a mano, de otro tipo, queda.
const REMOVABLE_EXTENSIONS: PackedStringArray = ["gd", "uid", "tscn", "po", "cfg", "md", "txt"]
const TIMEOUT_S := 60.0

var _http: HTTPRequest


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = TIMEOUT_S
	_http.use_threads = false
	add_child(_http)


## true si esta copia del addon es de desarrollo: el addon es un symlink al repo o está el plugin
## de dev al lado. Ahí el updater no reemplaza nada.
static func is_dev_copy() -> bool:
	var addons := DirAccess.open("res://addons")
	if addons and addons.is_link("forge_agent"):
		return true
	return DirAccess.dir_exists_absolute("res://addons/godot_agent_dev")


## `{release, error}`. `release` es {} si no hay uno más nuevo que la versión instalada.
func check(include_prerelease: bool = false) -> Dictionary:
	var response := await _fetch(API_RELEASES % REPO + "?per_page=10")
	if not response.error.is_empty():
		return {"release": {}, "error": response.error}
	var data: Variant = _parse_json(response.body.get_string_from_utf8())
	if not data is Array:
		return {"release": {}, "error": "GitHub answered something unexpected."}
	var release := pick_release(data, include_prerelease)
	if release.is_empty() or compare_versions(release.version, AddonVersion.version()) <= 0:
		return {"release": {}, "error": ""}
	return {"release": release, "error": ""}


## Baja los zips del release, los extrae y los valida. `{ok, dirs, error}`: `dirs` es carpeta del
## addon → carpeta extraída (lista para install()). AnvilMcp va solo si está instalado.
func download(release: Dictionary) -> Dictionary:
	var stage := ProjectSettings.globalize_path(STAGE_DIR)
	_remove_tree(stage)
	DirAccess.make_dir_recursive_absolute(stage)
	var zips := {"agent.zip": [str(release.zip_url), AGENT_FOLDERS]}
	if DirAccess.dir_exists_absolute("res://addons/" + ANVIL_FOLDER):
		if str(release.get("anvil_zip_url", "")).is_empty():
			return {"ok": false, "dirs": {}, "error": "The release has no AnvilMcp zip."}
		zips["anvil.zip"] = [str(release.anvil_zip_url), PackedStringArray([ANVIL_FOLDER])]
	var dirs: Dictionary = {}
	for zip_name: String in zips:
		var zip_path := stage.path_join(zip_name)
		_http.download_file = zip_path
		var response := await _fetch(str(zips[zip_name][0]))
		_http.download_file = ""
		if not response.error.is_empty():
			return {"ok": false, "dirs": {}, "error": response.error}
		for folder: String in zips[zip_name][1]:
			var extracted := extract(zip_path, stage.path_join("extracted").path_join(folder), str(release.version), folder)
			if not extracted.ok:
				return {"ok": false, "dirs": {}, "error": extracted.error}
			dirs[folder] = extracted.dir
	return {"ok": true, "dirs": dirs, "error": ""}


# --- estático (testeable sin red) ----------------------------------------------------------------

## -1, 0 o 1. Acepta "v1.2.3" y sufijos de pre-release ("1.3.0-beta.1" < "1.3.0").
static func compare_versions(a: String, b: String) -> int:
	var parts_a := _version_parts(a)
	var parts_b := _version_parts(b)
	for i in 3:
		if parts_a.numbers[i] != parts_b.numbers[i]:
			return 1 if parts_a.numbers[i] > parts_b.numbers[i] else -1
	if parts_a.pre == parts_b.pre:
		return 0
	if parts_a.pre.is_empty():
		return 1
	if parts_b.pre.is_empty():
		return -1
	return 1 if parts_a.pre > parts_b.pre else -1


## El release más nuevo de la lista de la API (sin borradores; pre-releases solo si se piden) que
## trae el zip del addon. `{version, tag, notes, zip_url, html_url, prerelease}` o {}.
static func pick_release(list: Array, include_prerelease: bool) -> Dictionary:
	var best: Dictionary = {}
	for item: Variant in list:
		if not item is Dictionary or bool(item.get("draft", false)):
			continue
		if bool(item.get("prerelease", false)) and not include_prerelease:
			continue
		var zip_url := ""
		var anvil_zip_url := ""
		for asset: Variant in item.get("assets", []):
			var asset_name := str(asset.get("name", "")) if asset is Dictionary else ""
			if asset_name.ends_with(".zip") and asset_name.begins_with(AGENT_ZIP_PREFIX):
				zip_url = str(asset.get("browser_download_url", ""))
			elif asset_name.ends_with(".zip") and asset_name.begins_with(ANVIL_ZIP_PREFIX):
				anvil_zip_url = str(asset.get("browser_download_url", ""))
		if zip_url.is_empty():
			continue
		var tag := str(item.get("tag_name", ""))
		var release := {
			"version": tag.trim_prefix("v"),
			"tag": tag,
			"notes": str(item.get("body", "")),
			"zip_url": zip_url,
			"anvil_zip_url": anvil_zip_url,
			"html_url": str(item.get("html_url", "")),
			"prerelease": bool(item.get("prerelease", false)),
		}
		if best.is_empty() or compare_versions(release.version, best.version) > 0:
			best = release
	return best


## Extrae `addons/<folder>/` del zip a `dest` y comprueba que su plugin.cfg (version.cfg en la
## librería común) diga `version`.
static func extract(zip_path: String, dest: String, version: String, folder: String = "forge_agent") -> Dictionary:
	var prefix := "addons/%s/" % folder
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return {"ok": false, "dir": "", "error": "The downloaded file is not a valid zip."}
	_remove_tree(dest)
	var count := 0
	for name: String in reader.get_files():
		if not name.begins_with(prefix) or name.ends_with("/"):
			continue
		var relative := name.trim_prefix(prefix)
		if not AcpRegistry.is_safe_relative(relative):
			continue
		var target := dest.path_join(relative)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file == null:
			reader.close()
			return {"ok": false, "dir": "", "error": "Could not write %s." % target}
		file.store_buffer(reader.read_file(name))
		file.close()
		count += 1
	reader.close()
	if count == 0:
		return {"ok": false, "dir": "", "error": "The zip doesn't have %s." % prefix.trim_suffix("/")}
	var marker_path := dest.path_join(_marker(dest))
	if not FileAccess.file_exists(marker_path):
		return {"ok": false, "dir": "", "error": "The zip has no %s." % _marker(dest)}
	var found := _read_plugin_version(marker_path)
	if compare_versions(found, version) != 0:
		return {"ok": false, "dir": "", "error": "The zip is version %s, not %s." % [found, version]}
	return {"ok": true, "dir": dest, "error": ""}


static func _read_plugin_version(path: String) -> String:
	var in_plugin := false
	for raw: String in FileAccess.get_file_as_string(path).split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("["):
			in_plugin = line == "[plugin]"
			continue
		if in_plugin and line.begins_with("version="):
			var value := line.trim_prefix("version=").strip_edges()
			if value.length() >= 2 and value.begins_with("\"") and value.ends_with("\""):
				return value.substr(1, value.length() - 2)
			return value
	return ""


## Copia el addon extraído sobre `target` (rutas absolutas). Borra lo que la versión nueva ya no
## trae (salvo KEEP y lo que no es de REMOVABLE_EXTENSIONS) y respalda en `backup` los
## USER_EDITABLE que cambian.
## `{ok, written, removed, backed_up, error}`.
static func install(staged: String, target: String, backup: String) -> Dictionary:
	var new_files := _list_files(staged)
	if not _marker(staged) in new_files:
		return {"ok": false, "written": 0, "removed": [], "backed_up": [], "error": "The new version has no plugin.cfg."}
	var backed_up: PackedStringArray = []
	for relative: String in USER_EDITABLE:
		var current := target.path_join(relative)
		if FileAccess.file_exists(current) and relative in new_files and FileAccess.get_file_as_string(current) != FileAccess.get_file_as_string(staged.path_join(relative)):
			DirAccess.make_dir_recursive_absolute(backup.path_join(relative).get_base_dir())
			DirAccess.copy_absolute(current, backup.path_join(relative))
			backed_up.append(relative)
	var written := 0
	for relative: String in new_files:
		if relative in KEEP:
			continue
		var destination := target.path_join(relative)
		DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
		if DirAccess.copy_absolute(staged.path_join(relative), destination) != OK:
			return {"ok": false, "written": written, "removed": [], "backed_up": backed_up, "error": "Could not write %s." % destination}
		written += 1
	var removed: PackedStringArray = []
	for relative: String in _list_files(target):
		if relative in new_files or relative in KEEP or not relative.get_extension() in REMOVABLE_EXTENSIONS:
			continue
		if DirAccess.remove_absolute(target.path_join(relative)) == OK:
			removed.append(relative)
	return {"ok": true, "written": written, "removed": removed, "backed_up": backed_up, "error": ""}


## El archivo con la versión: plugin.cfg en un plugin, version.cfg en la librería común.
static func _marker(dir: String) -> String:
	return "version.cfg" if FileAccess.file_exists(dir.path_join("version.cfg")) else "plugin.cfg"


static func _version_parts(text: String) -> Dictionary:
	var clean := text.strip_edges().trim_prefix("v")
	var dash := clean.find("-")
	var pre := clean.substr(dash + 1) if dash >= 0 else ""
	var numbers: Array[int] = [0, 0, 0]
	var pieces := (clean.left(dash) if dash >= 0 else clean).split(".")
	for i in mini(pieces.size(), 3):
		numbers[i] = int(pieces[i])
	return {"numbers": numbers, "pre": pre}


## Rutas relativas de todos los archivos bajo `root`.
static func _list_files(root: String, prefix: String = "") -> PackedStringArray:
	var result: PackedStringArray = []
	var dir := root.path_join(prefix) if not prefix.is_empty() else root
	if not DirAccess.dir_exists_absolute(dir):
		return result
	for file: String in DirAccess.get_files_at(dir):
		result.append(prefix.path_join(file) if not prefix.is_empty() else file)
	for sub: String in DirAccess.get_directories_at(dir):
		result.append_array(_list_files(root, prefix.path_join(sub) if not prefix.is_empty() else sub))
	return result


static func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for file: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


static func _parse_json(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


## `{body: PackedByteArray, error}`.
func _fetch(url: String) -> Dictionary:
	var headers := PackedStringArray(["User-Agent: godot-agent-harness/%s" % AddonVersion.version(), "Accept: application/vnd.github+json"])
	if _http.request(url, headers) != OK:
		return {"body": PackedByteArray(), "error": "Could not connect to GitHub."}
	var result: Array = await _http.request_completed
	if int(result[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"body": PackedByteArray(), "error": "No connection to GitHub (%d)." % int(result[0])}
	if int(result[1]) != 200:
		return {"body": PackedByteArray(), "error": "GitHub answered %d." % int(result[1])}
	return {"body": result[3], "error": ""}
