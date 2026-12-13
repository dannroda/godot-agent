extends "test_case.gd"
## Validación unificada de rutas res:// en ProtectedPaths y tools de AnvilMcp.

const ProtectedPaths := preload("res://addons/forge_anvil_common/core/protected_paths.gd")
const ResourceTools := preload("res://addons/anvil_mcp/mcp/tools/resource_tools.gd")
const SceneEditTools := preload("res://addons/anvil_mcp/mcp/tools/scene_edit_tools.gd")
const FileTools := preload("res://addons/anvil_mcp/mcp/tools/file_tools.gd")


func test_validate_res_read_and_write() -> void:
	assert_false(ProtectedPaths.validate_res_read("user://save.tres").error.is_empty(), "read rechaza user://")
	assert_false(ProtectedPaths.validate_res_read("res://../../etc/passwd").error.is_empty(), "read rechaza traversal")
	assert_true(ProtectedPaths.validate_res_read("res://project.godot").error.is_empty(), "read permite project.godot")
	assert_false(ProtectedPaths.validate_res_write("res://../../tmp/evil.tres").error.is_empty(), "write rechaza traversal")
	assert_false(ProtectedPaths.validate_res_write("res://addons/anvil_mcp/evil.gd").error.is_empty(), "write rechaza harness")
	assert_false(ProtectedPaths.validate_res_write("res://project.godot").error.is_empty(), "write rechaza project.godot")
	assert_eq(ProtectedPaths.validate_res_write("res://scripts//player.gd").path, "res://scripts/player.gd", "normaliza ruta válida")


func test_tools_reject_traversal_and_protected_paths() -> void:
	var res_tools := ResourceTools.new()
	assert_true(bool(res_tools._get_resource({"path": "user://evil.tres"}).get("isError", false)), "get_resource rechaza user://")
	assert_true(bool(res_tools._create_resource({"path": "res://addons/anvil_mcp/evil.tres", "type": "StyleBoxFlat"}).get("isError", false)), "create_resource rechaza harness")
	assert_true(bool(res_tools._set_resource_properties({"path": "res://../../evil.tres", "properties": {"x": 1}}).get("isError", false)), "set_resource_properties rechaza traversal")

	var scene_tools := SceneEditTools.new()
	assert_true(bool(scene_tools._create_scene({"path": "res://../../evil.tscn", "root_type": "Node", "root_name": "Evil"}).get("isError", false)), "create_scene rechaza traversal")
	assert_true(bool(scene_tools._create_scene({"path": "res://addons/anvil_mcp/evil.tscn", "root_type": "Node", "root_name": "Evil"}).get("isError", false)), "create_scene rechaza harness")
	var dummy := Node.new()
	var script_res: Variant = scene_tools._load_or_create_script("res://addons/anvil_mcp/evil.gd", dummy)
	assert_true(script_res is String, "attach_script rechaza carpeta protegida")
	dummy.free()

	var file_tools := FileTools.new()
	var tools := file_tools.tools()
	var copy_tool: Variant = null
	for t: Variant in tools:
		if t.name == "copy_file":
			copy_tool = t
			break
	assert_true(copy_tool != null, "existe copy_file")
	assert_eq(copy_tool.group_resolver.call({"from": "res://../../etc/passwd", "to": "res://tmp.txt"}), "shell", "copy_file con traversal pasa a shell")
