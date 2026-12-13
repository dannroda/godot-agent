extends "test_case.gd"
## Tablas de transición D61 y guardas de concurrencia agregadas en la revisión de código.

const AgentDock := preload("res://addons/forge_agent/ui/dock/agent_dock.gd")
const OneShotRun := preload("res://addons/forge_agent/oneshot/oneshot_run.gd")
const GodotAddonsTab := preload("res://addons/forge_agent/ui/extensions/godot_addons_tab.gd")
const McpStdioShim := preload("res://addons/forge_anvil_common/mcp/mcp_stdio_shim.gd")
const RunTools := preload("res://addons/anvil_mcp/mcp/tools/run_tools.gd")
const TestTools := preload("res://addons/anvil_mcp/mcp/tools/test_tools.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const SessionController := preload("res://addons/forge_agent/session/session_controller.gd")


func _check_table(states: Dictionary, transitions: Dictionary, label: String) -> void:
	for state: Variant in states.values():
		assert_true(transitions.has(state), "%s tiene fila para %s" % [label, state])
		var targets: Array = transitions.get(state, [])
		assert_false(state in targets, "%s sin auto-transición en %s" % [label, state])
		for target: Variant in targets:
			assert_true(target in states.values(), "%s target válido %s" % [label, target])


func test_d61_transition_tables() -> void:
	_check_table(AgentDock.QueueInterrupt, AgentDock.QUEUE_INTERRUPT_TRANSITIONS, "QueueInterrupt")
	_check_table(OneShotRun.TurnExecState, OneShotRun.TURN_EXEC_STATE_TRANSITIONS, "TurnExecState")
	_check_table(GodotAddonsTab.AddonFetchState, GodotAddonsTab.ADDON_FETCH_STATE_TRANSITIONS, "AddonFetchState")
	_check_table(McpStdioShim.OfflineState, McpStdioShim.OFFLINE_STATE_TRANSITIONS, "OfflineState")


func test_dock_cancel_clears_queue_interrupt() -> void:
	var dock := AgentDock.new()
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.setup(model, null, "/tmp")
	dock.set(&"_model", model)
	dock.set(&"_controller", controller)
	dock.call(&"_set_queue_interrupt", AgentDock.QueueInterrupt.FOR_QUEUE)
	assert_eq(dock.get(&"_queue_interrupt"), AgentDock.QueueInterrupt.FOR_QUEUE, "en FOR_QUEUE")
	dock.call(&"_on_cancel_requested")
	assert_eq(dock.get(&"_queue_interrupt"), AgentDock.QueueInterrupt.NONE, "Detener limpia QueueInterrupt")
	dock.free()


func test_run_tools_and_test_tools_concurrency_guards() -> void:
	var run_tools := RunTools.new()
	assert_false(run_tools.call(&"_skip_errors"), "sin scripts ni continue_errors")
	run_tools.set(&"_scripts_running", 2)
	assert_true(run_tools.call(&"_skip_errors"), "con 2 scripts corriendo")
	run_tools.set(&"_scripts_running", 1)
	assert_true(run_tools.call(&"_skip_errors"), "con 1 script restante sigue activo")
	run_tools.set(&"_scripts_running", 0)
	assert_false(run_tools.call(&"_skip_errors"), "al terminar todos vuelve a false")

	var test_tools := TestTools.new()
	test_tools.set(&"_running", true)
	var blocked: Dictionary = await test_tools.call(&"_run_tests", {})
	assert_true(bool(blocked.get("isError", false)), "rechaza run_tests concurrente durante scan")
	test_tools.stop()
	assert_false(bool(test_tools.get(&"_running")), "stop() limpia _running")
