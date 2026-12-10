extends "test_case.gd"
## godot.batch: validación previa, dry_run, ejecución en orden y rollback LIFO si falla un paso.

const ToolRegistry := preload("res://addons/anvil_mcp/mcp/tool_registry.gd")
const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const BatchTools := preload("res://addons/anvil_mcp/mcp/tools/batch_tools.gd")


func _make_registry() -> Dictionary:
	var registry := ToolRegistry.new()
	var weak_registry: WeakRef = weakref(registry)
	var log: Array[String] = []
	var batch := BatchTools.new()
	batch.registry_provider = func() -> Object: return weak_registry.get_ref() as Object
	var reverted: Array[String] = []
	batch.undo_step = func(info: Dictionary) -> String:
		reverted.append(str(info.get("action", "")))
		return ""
	registry.register(McpTool.create(
		"step_ok", ToolGroups.GROUP_EDIT_SCENE, "ok step",
		{"name": {"type": "string"}}, PackedStringArray(["name"]),
		func(args: Dictionary) -> Dictionary:
			log.append("ok:" + str(args.name))
			batch.record_edit_action({"action": "edit:" + str(args.name)})
			return McpTool.text("done " + str(args.name))))
	registry.register(McpTool.create(
		"step_fail", ToolGroups.GROUP_EDIT_SCENE, "failing step",
		{}, PackedStringArray(),
		func(_args: Dictionary) -> Dictionary:
			log.append("fail")
			return McpTool.error("boom")))
	registry.register_provider(batch)
	return {"registry": registry, "log": log, "reverted": reverted}


func test_dry_run_and_upfront_validation() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var log: Array = env.log

	var bad := await registry.call_tool("batch", {"steps": [
		{"tool": "step_ok", "arguments": {"name": "a"}},
		{"tool": "step_ok", "arguments": {}},
	]})
	assert_true(bool(bad.get("isError", false)), "falla validación previa si falta un parámetro en paso 2")
	assert_true(log.is_empty(), "no ejecuta paso 1 cuando paso 2 falla validación")

	var nested := await registry.call_tool("batch", {"steps": [{"tool": "batch", "arguments": {"steps": []}}]})
	assert_true(bool(nested.get("isError", false)), "prohíbe batch anidado")

	var dry := await registry.call_tool("batch", {"dry_run": true, "steps": [
		{"tool": "step_ok", "arguments": {"name": "a"}},
		{"tool": "step_ok", "arguments": {"name": "b"}},
	]})
	assert_false(bool(dry.get("isError", false)), "dry_run pasa con pasos válidos")
	assert_true(log.is_empty(), "dry_run no ejecuta ningún paso")


func test_executes_in_order_and_rolls_back_on_failure() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var log: Array = env.log
	var reverted: Array = env.reverted

	var ok_res := await registry.call_tool("batch", {"steps": [
		{"tool": "step_ok", "arguments": {"name": "first"}},
		{"tool": "step_ok", "arguments": {"name": "second"}},
	]})
	assert_false(bool(ok_res.get("isError", false)), "batch exitoso devuelve OK")
	assert_eq(log, ["ok:first", "ok:second"], "ejecuta en orden")
	assert_true(reverted.is_empty(), "no hace rollback cuando todo pasa")

	log.clear()
	var fail_res := await registry.call_tool("batch", {"steps": [
		{"tool": "step_ok", "arguments": {"name": "one"}},
		{"tool": "step_ok", "arguments": {"name": "two"}},
		{"tool": "step_fail", "arguments": {}},
	]})
	assert_true(bool(fail_res.get("isError", false)), "batch falla si falla el paso 3")
	assert_eq(reverted, ["edit:two", "edit:one"], "hace rollback en orden inverso (LIFO)")
