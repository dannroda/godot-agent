extends "test_case.gd"
## m13-33: el puente desde la 0.4.2 extrae la carpeta del zip del release y comprueba su versión.

const MissingParts := preload("res://addons/godot_agent/core/missing_parts.gd")
const ROOT := "res://tests/tmp/missing_parts"


func test_extract_folder() -> void:
	var root := ProjectSettings.globalize_path(ROOT)
	DirAccess.make_dir_recursive_absolute(root)
	var zip := root.path_join("release.zip")
	var packer := ZIPPacker.new()
	packer.open(zip)
	for entry: Array in [
		["addons/forge_anvil_common/version.cfg", "[plugin]\nversion=\"0.5.0\"\n"],
		["addons/forge_anvil_common/core/a.gd", "extends Node\n"],
		["addons/godot_agent/plugin.cfg", "[plugin]\nversion=\"0.5.0\"\n"],
	]:
		packer.start_file(entry[0])
		packer.write_file(str(entry[1]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	var dest := root.path_join("out")
	assert_eq(MissingParts.extract_folder(zip, "forge_anvil_common", dest, "0.5.0"), "", "extrae la carpeta")
	assert_true(FileAccess.file_exists(dest.path_join("core/a.gd")), "con sus subcarpetas")
	assert_false(FileAccess.file_exists(dest.path_join("plugin.cfg")), "solo esa carpeta")
	assert_false(MissingParts.extract_folder(zip, "forge_anvil_common", root.path_join("out2"), "0.6.0").is_empty(), "otra versión no")
	assert_false(DirAccess.dir_exists_absolute(root.path_join("out2")), "y no escribe nada")
	assert_false(MissingParts.extract_folder(zip, "anvil_mcp", root.path_join("out3"), "0.5.0").is_empty(), "un zip sin la carpeta no")
	assert_eq(MissingParts.missing(), PackedStringArray(), "en este repo no falta nada")
