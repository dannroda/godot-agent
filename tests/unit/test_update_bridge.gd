extends "test_case.gd"
## m13-34: el puente desde la 0.4.2 (release/godot_agent/plugin.gd, que viaja como addons/godot_agent en
## su propio zip) extrae las carpetas del release, pasa la config del proyecto y cambia los plugins activos.

const Bridge := preload("res://release/godot_agent/plugin.gd")
const ProjectToolLoader := preload("res://addons/anvil_mcp/mcp/project_tool_loader.gd")
const ROOT := "res://tests/tmp/update_bridge"


func test_extract_folder() -> void:
	var root := ProjectSettings.globalize_path(ROOT)
	DirAccess.make_dir_recursive_absolute(root)
	var zip := root.path_join("release.zip")
	var packer := ZIPPacker.new()
	packer.open(zip)
	for entry: Array in [
		["addons/forge_anvil_common/version.cfg", "[plugin]\nversion=\"0.5.0\"\n"],
		["addons/forge_anvil_common/core/a.gd", "extends Node\n"],
		["addons/forge_agent/plugin.cfg", "[plugin]\nversion=\"0.5.0\"\n"],
	]:
		packer.start_file(entry[0])
		packer.write_file(str(entry[1]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	var dest := root.path_join("out")
	assert_eq(Bridge.extract_folder(zip, "forge_anvil_common", dest, "0.5.0"), "", "extrae la carpeta")
	assert_true(FileAccess.file_exists(dest.path_join("core/a.gd")), "con sus subcarpetas")
	assert_false(FileAccess.file_exists(dest.path_join("plugin.cfg")), "solo esa carpeta")
	assert_false(Bridge.extract_folder(zip, "forge_anvil_common", root.path_join("out2"), "0.6.0").is_empty(), "otra versión no")
	assert_false(DirAccess.dir_exists_absolute(root.path_join("out2")), "y no escribe nada")
	assert_false(Bridge.extract_folder(zip, "anvil_mcp", root.path_join("out3"), "0.5.0").is_empty(), "un zip sin la carpeta no")



func test_enabled_and_project_config() -> void:
	var before := PackedStringArray(["res://addons/gdUnit4/plugin.cfg", "res://addons/godot_agent/plugin.cfg"])
	assert_eq(Bridge.enabled_after(before), PackedStringArray(["res://addons/gdUnit4/plugin.cfg", "res://addons/forge_agent/plugin.cfg", "res://addons/anvil_mcp/plugin.cfg"]), "sin el viejo, con los dos nuevos")
	assert_eq(Bridge.enabled_after(PackedStringArray(["res://addons/anvil_mcp/plugin.cfg"])), PackedStringArray(["res://addons/anvil_mcp/plugin.cfg", "res://addons/forge_agent/plugin.cfg"]), "sin repetir")
	var root := ProjectSettings.globalize_path(ROOT).path_join("config")
	Bridge.remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root.path_join("old/config"))
	var file := FileAccess.open(root.path_join("old/config/project_config.tres"), FileAccess.WRITE)
	file.store_string("[ext_resource type=\"Script\" path=\"res://addons/godot_agent/config/project_config.gd\" id=\"1\"]\nmine")
	file.close()
	Bridge.move_project_config(root.path_join("old"), root.path_join("new"))
	assert_eq(FileAccess.get_file_as_string(root.path_join("new/config/project_config.tres")), "[ext_resource type=\"Script\" path=\"res://addons/forge_agent/config/project_config.gd\" id=\"1\"]\nmine", "la config del proyecto pasa a la carpeta nueva, con su script ahí")
	Bridge.remove_tree(root.path_join("old"))
	assert_false(DirAccess.dir_exists_absolute(root.path_join("old")), "remove_tree borra la carpeta entera")


## Una tool de proyecto de antes de la 0.5 pasa a la base de AnvilMcp y su aprobación no cambia.
func test_project_tool_base_migration() -> void:
	var root := ProjectSettings.globalize_path(ROOT)
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("old_tool.gd")
	var old_source := "@tool\nextends \"%s\"\n" % ProjectToolLoader.OLD_BASE
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(old_source)
	file.close()
	var migrated := ProjectToolLoader.migrate_base(path, old_source)
	assert_eq(migrated, "@tool\nextends \"%s\"\n" % ProjectToolLoader.BASE, "la base nueva")
	assert_eq(FileAccess.get_file_as_string(path), migrated, "y queda escrita")
	assert_eq(ProjectToolLoader.migrate_base(path, migrated), migrated, "una vez")
	assert_eq(ProjectToolLoader.approval_key("p", path, old_source, ""), ProjectToolLoader.approval_key("p", path, migrated, ""), "aprobada antes, aprobada después")
	assert_false(ProjectToolLoader.approval_key("p", path, migrated + "#x", "") == ProjectToolLoader.approval_key("p", path, migrated, ""), "otro código, otra clave")


## Un plugin con otra versión que la librería común avisa (m13-34): pasa al instalar a mano un zip
## de una versión sobre el otro plugin de otra.
func test_version_mismatch() -> void:
	var AddonVersion := load("res://addons/forge_anvil_common/core/addon_version.gd")
	assert_eq(AddonVersion.mismatch("ForgeAgent", "res://addons/forge_agent/plugin.cfg"), "", "en este repo coinciden")
	assert_eq(AddonVersion.mismatch("AnvilMcp", "res://addons/anvil_mcp/plugin.cfg"), "", "los dos")
	var cfg := ProjectSettings.globalize_path(ROOT).path_join("other_plugin.cfg")
	DirAccess.make_dir_recursive_absolute(cfg.get_base_dir())
	var file := FileAccess.open(cfg, FileAccess.WRITE)
	file.store_string("[plugin]\nversion=\"9.9.9\"\n")
	file.close()
	var problem: String = AddonVersion.mismatch("AnvilMcp", cfg)
	assert_true(problem.contains("AnvilMcp 9.9.9") and problem.contains(AddonVersion.version()), "nombra las dos versiones · " + problem)
