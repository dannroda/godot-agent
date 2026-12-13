extends "test_case.gd"
## Eventos de input de set_input_action (m4-09).

const ProjectTools := preload("res://addons/anvil_mcp/mcp/tools/project_tools.gd")
const ProjectToolLoader := preload("res://addons/anvil_mcp/mcp/project_tool_loader.gd")
const ExportTools := preload("res://addons/anvil_mcp/mcp/tools/export_tools.gd")
const AgentProcess := preload("res://addons/forge_anvil_common/transport/agent_process.gd")


func test_key_events() -> void:
	var space: InputEventKey = ProjectTools.parse_event("Space")
	assert_eq(space.physical_keycode, KEY_SPACE, "tecla sola")
	var save: InputEventKey = ProjectTools.parse_event("key:Ctrl+Shift+S")
	assert_true(save.ctrl_pressed and save.shift_pressed and save.physical_keycode == KEY_S, "con modificadores")
	assert_eq(ProjectTools.describe_event(save), "key Ctrl+Shift+S (physical)", "descripción")
	var portable: InputEventKey = ProjectTools.parse_event("CmdOrCtrl+Z")
	assert_true(portable.command_or_control_autoremap, "CmdOrCtrl")
	assert_true(ProjectTools.parse_event("Spcae") is String, "tecla inexistente → error")
	assert_true(ProjectTools.parse_event("Hyper+A") is String, "modificador inexistente → error")


func test_mouse_and_joypad() -> void:
	var click: InputEventMouseButton = ProjectTools.parse_event("mouse:left")
	assert_eq(click.button_index, MOUSE_BUTTON_LEFT, "mouse")
	var jump: InputEventJoypadButton = ProjectTools.parse_event("joy_button:a")
	assert_eq(jump.button_index, JOY_BUTTON_A, "botón por nombre")
	assert_eq((ProjectTools.parse_event("joy_button:3") as InputEventJoypadButton).button_index, 3, "botón por número")
	var left: InputEventJoypadMotion = ProjectTools.parse_event("joy_axis:left_x:-")
	assert_true(left.axis == JOY_AXIS_LEFT_X and left.axis_value < 0, "eje con signo")
	assert_eq(ProjectTools.describe_event(left), "joy_axis left_x-", "descripción del eje")
	assert_true(ProjectTools.parse_event("joy_axis:left_x") is String, "eje sin signo → error")
	assert_true(ProjectTools.parse_event("wheel:up") is String, "tipo desconocido → error")
	assert_true(ProjectTools.parse_event(5) is String, "no string → error")


func test_project_tool_loader_rejects_node_and_missing_description() -> void:
	var dir := temp_dir("ptool_loader")
	var node_path := dir.path_join("bad_node.gd")
	var f1 := FileAccess.open(node_path, FileAccess.WRITE)
	f1.store_string("@tool\nextends Node\nfunc _description() -> String: return \"x\"\nfunc _parameters() -> Dictionary: return {}\nfunc _run(_a: Dictionary) -> Dictionary: return {}\n")
	f1.close()
	var loader := ProjectToolLoader.new()
	var res1: Dictionary = loader.call(&"_load", "bad_node", node_path)
	assert_true(res1.has("error") and str(res1.error).contains("RefCounted"), "rechaza Node sin fugar")

	var nodesc_path := dir.path_join("no_desc.gd")
	var f2 := FileAccess.open(nodesc_path, FileAccess.WRITE)
	f2.store_string("@tool\nextends RefCounted\nfunc _parameters() -> Dictionary: return {}\nfunc _run(_a: Dictionary) -> Dictionary: return {}\n")
	f2.close()
	var res2: Dictionary = loader.call(&"_load", "no_desc", nodesc_path)
	assert_true(res2.has("error"), "rechaza falta de _description()")


func test_export_tools_stop_clears_process() -> void:
	var exp := ExportTools.new()
	var proc := AgentProcess.new()
	exp.set(&"_process", proc)
	exp.stop()
	assert_eq(exp.get(&"_process"), null, "stop() limpia _process")
