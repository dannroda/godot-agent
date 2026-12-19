extends "test_case.gd"
## Matriz de permisos (spec §7).

const PermissionPolicy := preload("res://addons/forge_agent/session/permission_policy.gd")
const ToolGroups := preload("res://addons/anvil_mcp/common/mcp/tool_groups.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")

const M := SessionModel.HarnessMode


func test_default_matrix() -> void:
	var policy := PermissionPolicy.new()
	var expected := {
		"read": ["allow", "allow", "allow", "allow", "allow"],
		"diagnostics": ["allow", "allow", "allow", "allow", "allow"],
		"edit_scene": ["deny", "deny", "allow", "allow", "allow"],
		"edit_files": ["deny", "deny", "allow", "allow", "allow"],
		"run": ["deny", "ask", "allow", "allow", "allow"],
		"shell": ["deny", "deny", "ask", "ask", "ask"],
		"project": ["deny", "deny", "allow", "allow", "allow"],
	}
	for group: String in expected:
		for mode: int in [M.ASK, M.REVIEW, M.BUILD, M.ONESHOT, M.AUTO]:
			assert_eq(policy.decide(group, mode), expected[group][mode], "%s/%d" % [group, mode])
	assert_eq(policy.decide("other", M.ONESHOT), "ask", "grupo desconocido → ask")


func test_session_grant_only_lifts_ask() -> void:
	var policy := PermissionPolicy.new()
	policy.grant_for_session("shell")
	assert_eq(policy.decide("shell", M.BUILD), "allow", "ask → allow con permiso de sesión")
	assert_eq(policy.decide("shell", M.ASK), "deny", "deny no se levanta")
	policy.clear_session()
	assert_eq(policy.decide("shell", M.BUILD), "ask", "se olvida con la sesión")


func test_overrides() -> void:
	var policy := PermissionPolicy.new({"run": {"build": "allow"}, "shell": {"oneshot": "cualquiera"}})
	assert_eq(policy.decide("run", M.BUILD), "allow", "override válido")
	assert_eq(policy.decide("shell", M.ONESHOT), "ask", "override inválido se ignora")
	policy.set_matrix_value("read", M.ASK, "deny")
	assert_eq(policy.decide("read", M.ASK), "deny", "set_matrix_value")


## m11-71: Construir edita, corre y toca el proyecto sin preguntar; la shell, el Asset Store y las
## herramientas del proyecto siguen preguntando.
func test_build_edits_without_asking() -> void:
	var policy := PermissionPolicy.new()
	for group: String in ["edit_scene", "edit_files", "run", "project"]:
		assert_eq(policy.decide(group, M.BUILD), "allow", group)
	for group: String in ["shell", "addons", "project_tools"]:
		assert_eq(policy.decide(group, M.BUILD), "ask", group)


## m11-71: reiniciar el editor pregunta siempre: ni la matriz ni «siempre en esta sesión» lo cambian.
func test_restart_always_asks() -> void:
	var policy := PermissionPolicy.new({"restart_editor": {"build": "allow", "auto": "allow"}})
	for mode: int in [M.BUILD, M.AUTO, M.ONESHOT]:
		assert_eq(policy.decide("restart_editor", mode), "ask", "modo %d" % mode)
	for mode: int in [M.ASK, M.PLAN, M.REVIEW]:
		assert_eq(policy.decide("restart_editor", mode), "deny", "solo lectura %d" % mode)
	policy.grant_for_session("restart_editor")
	assert_eq(policy.decide("restart_editor", M.BUILD), "ask", "sin permiso de sesión")
	assert_false("restart_editor" in PermissionPolicy.GROUPS, "no está en la matriz de Settings")


## m11-70: Plan usa la columna de Preguntar (solo lectura); cambiarla en uno cambia el otro.
func test_plan_shares_ask_column() -> void:
	var policy := PermissionPolicy.new()
	for group: String in PermissionPolicy.DEFAULTS:
		assert_eq(policy.decide(group, M.PLAN), policy.decide(group, M.ASK), group)
	policy.set_matrix_value("read", M.PLAN, "deny")
	assert_eq(policy.matrix_value("read", M.ASK), "deny", "la misma columna")
	assert_eq(policy.subagent_limit(M.PLAN), policy.subagent_limit(M.ASK), "subagentes")


func test_kind_mapping() -> void:
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "read"}), "read", "read")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "search"}), "read", "search")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "edit"}), "edit_files", "edit")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "move"}), "edit_files", "move")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "delete"}), "edit_files", "delete")
	# Antigravity (m18-02): `godot_run_scene` con el server en _meta.mcp. El del addon lo decide el
	# server MCP; uno de terceros va a su grupo.
	var agy_godot := {"title": "godot_run_scene", "kind": "other", "_meta": {"mcp": {"tool": "run_scene", "server": "godot"}, "is_mcp_tool_call": true}}
	assert_true(PermissionPolicy.is_godot_mcp_tool(agy_godot), "Antigravity: una tool del addon")
	assert_eq(PermissionPolicy.mcp_server_of(agy_godot), "", "el addon no es un server de terceros")
	# `agy acp`: sin _meta, `name` mcp_godot_<tool>; cuenta solo si la tool es del addon.
	ToolGroups.godot_tool_names["validate_scripts"] = true
	assert_true(PermissionPolicy.is_godot_mcp_tool({"name": "mcp_godot_validate_scripts", "title": "Run mcp_godot_validate_scripts", "kind": "other"}), "agy acp: tool del addon")
	assert_true(PermissionPolicy.is_godot_mcp_tool({"title": "Run mcp_godot_validate_scripts", "kind": "other"}), "agy acp: por el título si no trae name")
	assert_false(PermissionPolicy.is_godot_mcp_tool({"name": "mcp_godot_docs_search", "title": "Run mcp_godot_docs_search", "kind": "other"}), "agy acp: un server de terceros godot_docs no")
	var agy_blender := {"title": "blender_get_scene", "kind": "other", "_meta": {"mcp": {"tool": "get_scene", "server": "blender"}}}
	# `agy acp` 1.5: name call_mcp_tool, kind execute y el server en rawInput.ServerName.
	var agy_call := func(server: String, tool: String) -> Dictionary:
		return {"name": "call_mcp_tool", "kind": "execute", "title": "MCP Tool " + tool, "rawInput": {"ServerName": server, "ToolName": tool, "Arguments": {}}}
	assert_true(PermissionPolicy.is_godot_mcp_tool(agy_call.call("godot", "run_scene")), "agy 1.5: tool del addon")
	assert_eq(PermissionPolicy.group_for_tool_call(agy_call.call("scompass", "list_docs")), PermissionPolicy.GROUP_READ, "agy 1.5: leer el tablero")
	assert_eq(PermissionPolicy.group_for_tool_call(agy_call.call("scompass", "add_task")), PermissionPolicy.mcp_group("scompass"), "agy 1.5: escribir el tablero")
	assert_eq(PermissionPolicy.group_for_tool_call(agy_call.call("blender", "list_docs")), PermissionPolicy.mcp_group("blender"), "agy 1.5: el mismo nombre en otro server no es del tablero")
	assert_false(PermissionPolicy.is_godot_mcp_tool({"name": "run_command", "kind": "execute", "title": "MCP Tool x", "rawInput": {"ServerName": "godot"}}), "solo call_mcp_tool")
	assert_false(PermissionPolicy.is_godot_mcp_tool(agy_blender), "Antigravity: una de terceros no es del addon")
	assert_eq(PermissionPolicy.group_for_tool_call(agy_blender), PermissionPolicy.mcp_group("blender"), "va al grupo de su server")
	assert_false(PermissionPolicy.is_godot_mcp_tool({"title": "godot_thing", "kind": "other"}), "sin _meta no se adivina por el título")
	# claude-agent-acp 0.113: el título es `godot: project_map`; el nombre real, el del tool_call de antes.
	var claude_godot := {"toolCallId": "t1", "title": "godot: project_map", "kind": "other"}
	assert_false(PermissionPolicy.is_godot_mcp_tool(claude_godot), "por el título solo no (un Bash se titula con su comando)")
	assert_true(PermissionPolicy.is_godot_mcp_tool(PermissionPolicy.with_tool_name(claude_godot, "mcp__godot__project_map")), "con el toolName, del addon")
	var claude_blender := PermissionPolicy.with_tool_name({"title": "blender: get_scene", "kind": "other"}, "mcp__blender__get_scene")
	assert_eq(PermissionPolicy.group_for_tool_call(claude_blender), PermissionPolicy.mcp_group("blender"), "uno de terceros, a su grupo")
	assert_eq(PermissionPolicy.with_tool_name({"title": "ls"}, "Bash"), {"title": "ls"}, "una que no es MCP queda igual")
	var new_title := preload("res://addons/forge_agent/session/tool_call.gd").new()
	new_title.apply({"toolCallId": "t1", "title": "godot: project_map", "kind": "other", "_meta": {"claudeCode": {"toolName": "mcp__godot__project_map"}}})
	assert_eq([new_title.is_godot_tool(), new_title.godot_tool_name(), new_title.display_name()], [true, "project_map", "godot.project_map"], "el ToolCall la reconoce por el toolName")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "execute"}), "shell", "execute")
	assert_eq(PermissionPolicy.group_for_tool_call({"kind": "fetch"}), "other", "fetch → other")
	assert_true(PermissionPolicy.is_godot_mcp_tool({"title": "mcp__godot__scene_tree"}), "tool del server godot")
	assert_false(PermissionPolicy.is_godot_mcp_tool({"title": "Bash"}), "otra tool")


func test_auto_overrides() -> void:
	var policy := PermissionPolicy.new({"shell": {"auto": "deny"}, "run": {"auto": "ask"}})
	assert_eq(policy.decide("shell", M.AUTO), "deny", "override de Auto")
	assert_eq(policy.decide("run", M.AUTO), "ask", "run en Auto con override")
	assert_eq(policy.decide("run", M.ONESHOT), "allow", "no toca One-shot")
	policy.set_matrix_value("edit_files", M.AUTO, "ask")
	assert_eq(policy.overrides.edit_files, {"auto": "ask"}, "se guarda con la clave auto")


## Antigravity (m18-02) titula sus tools MCP `<server>_<tool>`: en la UI se muestran como `server.tool`
## con lo que dice `_meta.mcp`.
func test_antigravity_tool_display_name() -> void:
	var ToolCall := preload("res://addons/forge_agent/session/tool_call.gd")
	var call := ToolCall.new()
	call.apply({"toolCallId": "t1", "title": "godot_run_scene", "_meta": {"mcp": {"tool": "run_scene", "server": "godot"}, "is_mcp_tool_call": true}})
	assert_eq(call.display_name(), "godot.run_scene", "nombre de _meta.mcp")
	var plain := ToolCall.new()
	plain.apply({"toolCallId": "t2", "title": "mcp__blender__get_scene"})
	assert_eq(plain.display_name(), "blender.get_scene", "Claude Code sigue igual")
	var agy := ToolCall.new()
	agy.apply({"toolCallId": "t3", "name": "call_mcp_tool", "kind": "execute", "title": "MCP Tool list_docs", "rawInput": {"ServerName": "scompass", "ToolName": "list_docs", "Arguments": {}}})
	assert_eq(agy.display_name(), "scompass.list_docs", "agy acp 1.5: server y tool de rawInput")


func test_colliding_godot_mcp_server() -> void:
	assert_true(PermissionPolicy.is_colliding_godot_mcp_server("godot_fb09e952"), "hash de colisión de Antigravity")
	assert_true(PermissionPolicy.is_colliding_godot_mcp_server("godot_1234abcd"), "otro hash hex")
	assert_false(PermissionPolicy.is_colliding_godot_mcp_server("godot"), "el del addon no es colisión")
	assert_false(PermissionPolicy.is_colliding_godot_mcp_server("godot_docs"), "un server llamado godot_docs no")
	var renamed := {"name": "call_mcp_tool", "kind": "execute", "title": "MCP Tool create_scene", "rawInput": {"ServerName": "godot_fb09e952", "ToolName": "create_scene", "Arguments": {}}}
	assert_false(PermissionPolicy.is_godot_mcp_tool(renamed), "un godot_<hash> no se trata como el MCP del addon")
