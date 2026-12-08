@tool
extends EditorExportPlugin
## Nada de AnvilMcp llega a un juego exportado: ni su carpeta, ni la librería común, ni las tools del
## proyecto (extienden un script de AnvilMcp y en el juego no cargan). Quita el autoload de playtest si
## quedó registrado (spec §2).

const ProjectDirs := preload("res://addons/forge_anvil_common/core/project_dirs.gd")
const PlaytestAutoload := preload("res://addons/forge_anvil_common/playtest/playtest_autoload.gd")
const SKIPPED: PackedStringArray = ["res://addons/anvil_mcp/", "res://addons/forge_anvil_common/"]

## Callable(): quita el autoload de playtest (remove_autoload_singleton es de EditorPlugin).
var remove_playtest_autoload: Callable
var _tools_prefix := ProjectDirs.PROJECT_TOOLS_DEFAULT + "/"


## Ordena antes que el plugin de GDScript, que remapea .gd → .gdc y corta la cadena (D10).
func _get_name() -> String:
	return "!AnvilExcludeAddon"


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	_tools_prefix = ProjectDirs.resolve(str(ProjectSettings.get_setting("anvil_mcp/tools/project_tools_dir", "")), ProjectDirs.PROJECT_TOOLS_DEFAULT) + "/"
	if PlaytestAutoload.is_registered():
		push_error("AnvilMcp: the playtest autoload '%s' was still registered at export time (was a playtest left open?). It was removed before generating the export." % PlaytestAutoload.NAME)
		if remove_playtest_autoload.is_valid():
			remove_playtest_autoload.call()


func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if path.begins_with(_tools_prefix) or Array(SKIPPED).any(func(dir: String) -> bool: return path.begins_with(dir)):
		skip()
