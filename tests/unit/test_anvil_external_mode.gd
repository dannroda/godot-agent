extends "test_case.gd"
## Modo Ask / Auto para agentes externos en AnvilMcp (EditorSettings, nunca project.godot).

const Anvil := preload("res://addons/anvil_mcp/mcp/anvil.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")


func test_ask_mode_only_allows_read_and_diagnostics() -> void:
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_READ), "Ask permite read")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_DIAGNOSTICS), "Ask permite diagnostics")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_EDIT_SCENE), "Ask pregunta edit_scene")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_EDIT_FILES), "Ask pregunta edit_files")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_RUN), "Ask pregunta run")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_PROJECT), "Ask pregunta project")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_PROJECT_TOOLS), "Ask pregunta project_tools")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_ADDONS), "Ask pregunta addons")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_ASK, ToolGroups.GROUP_RESTART), "Ask pregunta restart_editor")


func test_auto_mode_allows_edits_run_and_project_but_not_restart_or_addons() -> void:
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_READ), "Auto permite read")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_DIAGNOSTICS), "Auto permite diagnostics")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_EDIT_SCENE), "Auto permite edit_scene")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_EDIT_FILES), "Auto permite edit_files")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_RUN), "Auto permite run")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_PROJECT), "Auto permite project")
	assert_true(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_PROJECT_TOOLS), "Auto permite project_tools aprobadas")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_ADDONS), "Auto sigue preguntando addons")
	assert_false(Anvil.external_auto_allowed(Anvil.MODE_AUTO, ToolGroups.GROUP_RESTART), "Auto sigue preguntando restart_editor")
	assert_false(Anvil.external_auto_allowed("unknown", ToolGroups.GROUP_EDIT_FILES), "modo desconocido cae a Ask")


func test_authorize_uses_external_mode_provider() -> void:
	var anvil := Anvil.new(null)
	anvil.external_mode_provider = func() -> String: return Anvil.MODE_AUTO
	assert_true(await anvil.call(&"_authorize", Anvil.EXTERNAL_CALLER, ToolGroups.GROUP_EDIT_SCENE, "godot.add_node", "add"), "EXTERNAL_CALLER pasa sin diálogo en Auto")
	assert_true(await anvil.call(&"_authorize", Anvil.EXTERNAL_CALLER, ToolGroups.GROUP_RUN, "godot.run_scene", "run"), "EXTERNAL_CALLER corre el juego sin diálogo en Auto")
	anvil.free()
