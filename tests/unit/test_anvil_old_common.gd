extends "test_case.gd"
## m13-39: AnvilMcp borra addons/forge_anvil_common/ (la carpeta de la librería hasta 0.6.x), salvo que
## godot-manager la liste en plugins.lock.

const AnvilPlugin := preload("res://addons/anvil_mcp/plugin.gd")


func _root(tag: String) -> String:
	var root := "user://test_old_common_%s" % tag
	load(AnvilPlugin.UPDATER_PATH)._remove_tree(ProjectSettings.globalize_path(root))
	DirAccess.make_dir_recursive_absolute(root.path_join(AnvilPlugin.OLD_COMMON).path_join("core"))
	FileAccess.open(root.path_join(AnvilPlugin.OLD_COMMON).path_join("version.cfg"), FileAccess.WRITE).store_string("[plugin]\nversion=\"0.7.0\"\n")
	return root


func test_removes_old_folder() -> void:
	var root := _root("plain")
	assert_true(AnvilPlugin.remove_old_common(root), "la borra")
	assert_false(DirAccess.dir_exists_absolute(root.path_join(AnvilPlugin.OLD_COMMON)), "no queda")
	assert_false(AnvilPlugin.remove_old_common(root), "sin carpeta, nada que hacer")


func test_keeps_folder_managed_by_godot_manager() -> void:
	var root := _root("managed")
	FileAccess.open(root.path_join("plugins.lock"), FileAccess.WRITE).store_string('{"schema":1,"plugins":{"godot-agent":{"files":{"addons/forge_anvil_common/version.cfg":"x"}}}}')
	assert_false(AnvilPlugin.remove_old_common(root), "la deja si está en plugins.lock")
	assert_true(DirAccess.dir_exists_absolute(root.path_join(AnvilPlugin.OLD_COMMON)), "sigue ahí")
	FileAccess.open(root.path_join("plugins.lock"), FileAccess.WRITE).store_string('{"schema":1,"plugins":{"anvil-mcp":{"files":{"addons/anvil_mcp/plugin.cfg":"x"}}}}')
	assert_true(AnvilPlugin.remove_old_common(root), "con un lock que no la lista, la borra")
