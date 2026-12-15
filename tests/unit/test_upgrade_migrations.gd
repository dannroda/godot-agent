extends "test_case.gd"
## Migraciones al actualizar desde versiones viejas, y el aviso de versiones mezcladas (m13-34).

const ProjectToolLoader := preload("res://addons/anvil_mcp/mcp/project_tool_loader.gd")
const ROOT := "res://tests/tmp/upgrade_migrations"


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
	var AddonVersion := load("res://addons/anvil_mcp/common/core/addon_version.gd")
	assert_eq(AddonVersion.mismatch("AnvilMcp", "res://addons/anvil_mcp/plugin.cfg"), "", "los dos")
	var cfg := ProjectSettings.globalize_path(ROOT).path_join("other_plugin.cfg")
	DirAccess.make_dir_recursive_absolute(cfg.get_base_dir())
	var file := FileAccess.open(cfg, FileAccess.WRITE)
	file.store_string("[plugin]\nversion=\"9.9.9\"\n")
	file.close()
	var problem: String = AddonVersion.mismatch("AnvilMcp", cfg)
	assert_true(problem.contains("AnvilMcp 9.9.9") and problem.contains(AddonVersion.version()), "nombra las dos versiones · " + problem)
