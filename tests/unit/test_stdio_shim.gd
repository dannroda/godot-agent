extends "test_case.gd"
## Cómo elige el shim stdio el editor (m13-37): el proyecto del agente, el más nuevo con ventana, el
## elegido con `editors`. El recorrido con procesos de verdad está en tests/shim_discovery_check.py.

const Shim := preload("res://addons/forge_anvil_common/mcp/mcp_stdio_shim.gd")
const StdioShimInstaller := preload("res://addons/forge_anvil_common/mcp/stdio_shim_installer.gd")


func _editor(pid: int, project: String, started: int, offline: bool = false) -> Dictionary:
	return {"pid": pid, "project": project, "started": started, "offline": offline, "url": "http://127.0.0.1:1/mcp", "token": "t"}


## Como _editors(): el más nuevo primero.
func _newest_first(editors: Array[Dictionary]) -> Array[Dictionary]:
	editors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.started) > int(b.started))
	return editors


func test_project_of_walks_up_to_project_godot() -> void:
	var root := ProjectSettings.globalize_path(temp_dir("shim_project_of"))
	DirAccess.make_dir_recursive_absolute(root.path_join("game/scenes/deep"))
	FileAccess.open(root.path_join("game/project.godot"), FileAccess.WRITE).close()
	assert_eq(Shim.project_of(root.path_join("game/scenes/deep")), root.path_join("game"), "desde una subcarpeta")
	assert_eq(Shim.project_of(root.path_join("game")), root.path_join("game"), "desde la carpeta del proyecto")
	assert_eq(Shim.project_of(root.path_join("game/scenes/deep/")), root.path_join("game"), "con / al final")
	assert_eq(Shim.project_of(root), "", "fuera del proyecto")
	assert_eq(Shim.project_of(""), "", "vacío")
	DirAccess.remove_absolute(root.path_join("game/project.godot"))


func test_choose_prefers_the_agents_project_and_a_real_editor() -> void:
	var shim: Object = Shim.new()
	var editors := _newest_first([_editor(10, "/a", 100), _editor(20, "/b", 300), _editor(30, "/a", 200, true)])
	shim.set(&"_project", "/a")
	assert_eq(int(shim.call(&"_choose", editors).get("pid", 0)), 10, "el de su proyecto con ventana, aunque B y el headless sean más nuevos")
	editors = _newest_first([_editor(10, "/a", 100), _editor(11, "/a", 150)])
	assert_eq(int(shim.call(&"_choose", editors).get("pid", 0)), 11, "dos en el proyecto: el más nuevo")
	editors = _newest_first([_editor(30, "/a", 200, true), _editor(20, "/b", 300)])
	assert_eq(int(shim.call(&"_choose", editors).get("pid", 0)), 30, "sin editor con ventana: el headless")
	editors = _newest_first([_editor(20, "/b", 300)])
	assert_true(shim.call(&"_choose", editors).is_empty(), "nada del proyecto: ninguno (el de B no)")
	shim.free()


func test_choose_without_a_project() -> void:
	var shim: Object = Shim.new()
	var one := _newest_first([_editor(10, "/a", 100), _editor(11, "/a", 200)])
	assert_eq(int(shim.call(&"_choose", one).get("pid", 0)), 11, "un solo proyecto abierto: ese")
	var two := _newest_first([_editor(10, "/a", 100), _editor(20, "/b", 300)])
	assert_true(shim.call(&"_choose", two).is_empty(), "dos proyectos: ninguno, el agente elige con editors")
	assert_true(shim.call(&"_choose", _newest_first([])).is_empty(), "ninguno abierto")
	shim.free()


func test_choose_keeps_the_pinned_editor_while_it_is_open() -> void:
	var shim: Object = Shim.new()
	var editors := _newest_first([_editor(10, "/a", 100), _editor(20, "/b", 300)])
	shim.set(&"_project", "/a")
	shim.set(&"_pinned", 20)
	assert_eq(int(shim.call(&"_choose", editors).get("pid", 0)), 20, "el elegido con pid, aunque sea de otro proyecto")
	editors = _newest_first([_editor(10, "/a", 100)])
	assert_eq(int(shim.call(&"_choose", editors).get("pid", 0)), 10, "se cerró: vuelve al proyecto")
	assert_eq(int(shim.get(&"_pinned")), 0, "y se olvida el pid")
	shim.free()


func test_installer_reads_the_shim_revision() -> void:
	assert_true(StdioShimInstaller.revision_of(FileAccess.get_file_as_string(StdioShimInstaller.SHIM_SOURCE)) > 0, "el shim declara REVISION")
	assert_eq(StdioShimInstaller.revision_of("extends Node\nconst REVISION := 7\n"), 7, "la lee")
	assert_eq(StdioShimInstaller.revision_of("extends Node\n"), 0, "sin REVISION: 0")
