extends "test_case.gd"
## m13-40: ForgeAgent carga el agente solo con AnvilMcp en una versión aceptada; si no, ofrece instalarlo.

const Installer := preload("res://addons/forge_agent/anvil_installer.gd")


func _root(tag: String) -> String:
	var root := ProjectSettings.globalize_path("user://test_anvil_installer_%s" % tag)
	_rm(root)
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _rm(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for file: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in DirAccess.get_directories_at(path):
		_rm(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path, FileAccess.WRITE).store_string(text)


func test_versions() -> void:
	assert_eq(Installer.compare("0.7.0", "0.7.0"), 0, "igual")
	assert_eq(Installer.compare("v0.7.10", "0.7.9"), 1, "numérico, no alfabético")
	assert_eq(Installer.compare("0.7.0-beta.1", "0.7.0"), -1, "la pre-release va antes")
	assert_true(Installer.accepts(Installer.ANVIL_VERSIONS[0]), "la mínima entra")
	assert_false(Installer.accepts(Installer.ANVIL_VERSIONS[1]), "el tope no")
	assert_false(Installer.accepts("0.6.7"), "la de antes de mover la librería no")
	assert_false(Installer.accepts(""), "sin versión no")


func test_usable() -> void:
	var root := _root("usable")
	assert_false(Installer.usable(root), "sin AnvilMcp no")
	_write(root.path_join("addons/anvil_mcp/plugin.cfg"), "[plugin]\nversion=\"%s\"\n" % Installer.ANVIL_VERSIONS[0])
	assert_eq(Installer.installed_version(root), Installer.ANVIL_VERSIONS[0], "lee la versión")
	assert_false(Installer.usable(root), "sin la librería común no")
	_write(root.path_join("addons/anvil_mcp/common/version.cfg"), "[plugin]\n")
	assert_true(Installer.usable(root), "con los dos, sí")
	_write(root.path_join("addons/anvil_mcp/plugin.cfg"), "[plugin]\nversion=\"0.6.7\"\n")
	assert_false(Installer.usable(root), "fuera de rango no")
	_write(root.path_join("addons/godot_agent_dev/plugin.cfg"), "[plugin]\n")
	assert_true(Installer.usable(root), "en la copia de desarrollo no se mira la versión")


func test_pick() -> void:
	var low := Installer.ANVIL_VERSIONS[0]
	var newer := "%s.%s.9" % [low.get_slice(".", 0), low.get_slice(".", 1)]
	var list := [
		{"tag_name": "v" + low, "assets": [{"name": "anvil-mcp-v%s.zip" % low, "browser_download_url": "u1"}]},
		{"tag_name": "v" + newer, "assets": [{"name": "forge-agent-v%s.zip" % newer, "browser_download_url": "x"}, {"name": "anvil-mcp-v%s.zip" % newer, "browser_download_url": "u2"}]},
		{"tag_name": "v" + Installer.ANVIL_VERSIONS[1], "assets": [{"name": "anvil-mcp-v%s.zip" % Installer.ANVIL_VERSIONS[1], "browser_download_url": "u3"}]},
		{"tag_name": "v%s.10" % low.left(low.rfind(".")), "prerelease": true, "assets": [{"name": "anvil-mcp-v%s.10.zip" % low.left(low.rfind(".")), "browser_download_url": "u4"}]},
	]
	assert_eq(Installer.pick(list), {"version": newer, "zip_url": "u2"}, "la estable más nueva dentro del rango, con su zip")
	assert_eq(Installer.pick([{"tag_name": "v" + low, "assets": []}]), {}, "sin zip, nada")


func test_extract_and_managed() -> void:
	var root := _root("extract")
	var zip := root.path_join("a.zip")
	var packer := ZIPPacker.new()
	packer.open(zip)
	for entry: Array in [["addons/anvil_mcp/plugin.cfg", "cfg"], ["addons/anvil_mcp/common/core/a.gd", "gd"], ["addons/other/x.gd", "no"], ["addons/anvil_mcp/../../evil.txt", "no"]]:
		packer.start_file(entry[0])
		packer.write_file(str(entry[1]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	var project := root.path_join("project")
	assert_eq(Installer.extract(zip, project), "", "extrae")
	assert_eq(FileAccess.get_file_as_string(project.path_join("addons/anvil_mcp/common/core/a.gd")), "gd", "byte a byte")
	assert_false(FileAccess.file_exists(project.path_join("addons/other/x.gd")), "solo addons/anvil_mcp")
	assert_false(FileAccess.file_exists(root.path_join("evil.txt")), "sin salir de la carpeta")
	assert_false(Installer.managed(project), "sin godot-manager")
	_write(project.path_join("plugins.lock"), "{}")
	assert_true(Installer.managed(project), "con plugins.lock")
