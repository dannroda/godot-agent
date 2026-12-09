@tool
extends RefCounted
## Lee y parchea el exclude_filter de export_presets.cfg (red de seguridad, spec §2).

const ProjectConfig := preload("../config/project_config.gd")
const ProjectDirs := preload("res://addons/forge_anvil_common/core/project_dirs.gd")

const PRESETS_PATH := "res://export_presets.cfg"
const FILTER := "addons/forge_agent/*"
const ADDON_DIR := "addons/forge_agent"
## AnvilMcp y la librería común, si están instaladas: tampoco van en un juego exportado.
const EXTRA_ADDON_FILTERS: PackedStringArray = ["addons/anvil_mcp/*", "addons/forge_anvil_common/*"]
## Archivos de prueba de una carpeta: si el filtro deja afuera todos, deja afuera cualquiera. Uno
## con un nombre y una extensión que no existen hace que `*.gd, *.cfg` no cuente como excluida.
const _PROBE_FILES: PackedStringArray = ["plugin.cfg", "core/agent_log.gd", "__probe__/x/y.probe"]


## Lo que cada preset tiene que excluir: el addon y, si existe, la carpeta de las tools del proyecto
## (m11-46): extienden un script del addon, así que en un juego exportado no cargan.
static func wanted_filters() -> PackedStringArray:
	var result := PackedStringArray([FILTER])
	for extra: String in EXTRA_ADDON_FILTERS:
		if DirAccess.dir_exists_absolute("res://" + extra.trim_suffix("/*")):
			result.append(extra)
	var tools_dir := ProjectDirs.resolve(str(ProjectConfig.load_or_default().get(&"project_tools_dir")), ProjectDirs.PROJECT_TOOLS_DEFAULT)
	if DirAccess.dir_exists_absolute(tools_dir):
		result.append(tools_dir.trim_prefix("res://") + "/*")
	return result


## Los filtros para los mensajes: «addons/forge_agent/*, agent_tools/*».
static func filters_text() -> String:
	return ", ".join(wanted_filters())


static func presets_file_exists() -> bool:
	return FileAccess.file_exists(PRESETS_PATH)


## Nombres de los presets cuyo exclude_filter no excluye el addon.
static func presets_missing_filter(path: String = PRESETS_PATH, wanted: PackedStringArray = wanted_filters()) -> PackedStringArray:
	var missing: PackedStringArray = []
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return missing
	for section: String in _preset_sections(cfg):
		var filter: String = str(cfg.get_value(section, "exclude_filter", ""))
		if not filter_excludes_addon(filter) or not _missing_extras(filter, wanted).is_empty():
			missing.append(str(cfg.get_value(section, "name", section)))
	return missing


static func filter_excludes_addon(filter: String) -> bool:
	return filter_excludes_dir(filter, ADDON_DIR)


## true si el exclude_filter deja afuera todo lo de `dir` ("addons/forge_agent"), evaluado como
## Godot (EditorExportPlatform::_edit_files_with_filter, m0-07): cada patrón de la lista separada
## por comas, sin espacios a los costados, contra la ruta con y sin res://, con String.matchn (`*`
## cruza carpetas y no distingue mayúsculas). Así `addons/*`, `res://*/forge_agent/*` o `addons/**`
## también excluyen el addon, no solo el texto literal.
static func filter_excludes_dir(filter: String, dir: String) -> bool:
	var patterns: Array[String] = []
	for token: String in filter.split(","):
		if not token.strip_edges().is_empty():
			patterns.append(token.strip_edges())
	if patterns.is_empty():
		return false
	dir = dir.trim_prefix("res://").trim_suffix("/")
	for file: String in _PROBE_FILES:
		var path := "%s/%s" % [dir, file]
		if not patterns.any(func(pattern: String) -> bool: return ("res://" + path).matchn(pattern) or path.matchn(pattern)):
			return false
	return true


static func add_filter(filter: String, wanted: PackedStringArray = [FILTER]) -> String:
	var tokens: PackedStringArray = []
	if not filter.strip_edges().is_empty():
		tokens.append(filter.strip_edges())
	if not filter_excludes_addon(filter):
		tokens.append(FILTER)
	tokens.append_array(_missing_extras(filter, wanted))
	return ", ".join(tokens)


## Los filtros de `wanted` (salvo el del addon) cuya carpeta `filter` no deja afuera.
static func _missing_extras(filter: String, wanted: PackedStringArray) -> PackedStringArray:
	var result: PackedStringArray = []
	for extra: String in wanted:
		if extra != FILTER and not filter_excludes_dir(filter, extra.trim_suffix("*").trim_suffix("*")):
			result.append(extra)
	return result


## Agrega el filtro a todos los presets que no lo tienen. Devuelve los nombres parcheados.
static func patch_presets(path: String = PRESETS_PATH, wanted: PackedStringArray = wanted_filters()) -> PackedStringArray:
	var patched: PackedStringArray = []
	var cfg := ConfigFile.new()
	var err := cfg.load(path)
	if err != OK:
		push_error("Godot Agent: could not read %s (%s)." % [path, error_string(err)])
		return patched
	for section: String in _preset_sections(cfg):
		var filter: String = str(cfg.get_value(section, "exclude_filter", ""))
		if filter_excludes_addon(filter) and _missing_extras(filter, wanted).is_empty():
			continue
		cfg.set_value(section, "exclude_filter", add_filter(filter, wanted))
		patched.append(str(cfg.get_value(section, "name", section)))
	if patched.is_empty():
		return patched
	err = cfg.save(path)
	if err != OK:
		push_error("Godot Agent: could not save %s (%s)." % [path, error_string(err)])
		return PackedStringArray()
	return patched


## Secciones "preset.N" (no "preset.N.options").
static func _preset_sections(cfg: ConfigFile) -> PackedStringArray:
	var sections: PackedStringArray = []
	for section: String in cfg.get_sections():
		if section.begins_with("preset.") and section.count(".") == 1:
			sections.append(section)
	return sections
