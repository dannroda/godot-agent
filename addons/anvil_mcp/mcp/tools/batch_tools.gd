@tool
extends RefCounted
## Ejecuta varios pasos de tools `godot.*` en secuencia (`godot.batch`), validando todos antes de
## empezar, con soporte `dry_run` y rollback automático vía `EditorUndo` si un paso falla.

const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const EditorUndo := preload("res://addons/anvil_mcp/editor/editor_undo.gd")

const MAX_STEPS := 50
const FORBIDDEN_TOOLS: PackedStringArray = ["batch", "restart_editor"]
const STEPS_PROPERTIES := {
	"steps": {
		"type": "array",
		"description": "Ordered list of {tool, arguments} steps to execute (max 50).",
		"items": {
			"type": "object",
			"properties": {
				"tool": {"type": "string", "description": "Tool name without the godot. prefix (e.g. add_node, set_properties)."},
				"arguments": {"type": "object", "description": "Arguments object for that tool."},
			},
			"required": ["tool"],
		},
	},
	"dry_run": {"type": "boolean", "description": "Validate all steps without executing them."},
}

## `() -> Object`: devuelve el ToolRegistry sin armar un ciclo de referencias.
var registry_provider: Callable
## `(info: Dictionary) -> String`: deshace un paso de undo ("" si ok). Por defecto EditorUndo.undo.
var undo_step: Callable = EditorUndo.undo

var _undo_stack: Array[Dictionary] = []
var _recording: bool = false


func tools() -> Array[McpTool]:
	var tool := McpTool.create(
		"batch",
		ToolGroups.GROUP_READ,
		"Runs multiple godot.* tool calls in sequence. Validates every step upfront; with dry_run: true validates without changing anything. If any step fails, automatically rolls back prior undoable scene edits in reverse order.",
		STEPS_PROPERTIES,
		PackedStringArray(["steps"]),
		_run_batch)
	McpTool.with_hints(tool, {"readOnlyHint": false, "destructiveHint": true, "idempotentHint": false})
	return [tool]


## Llamado por AnvilMcp cuando una tool emite `edit_action`, para registrar pasos deshacibles del batch activo.
func record_edit_action(info: Dictionary) -> void:
	if _recording and not info.is_empty():
		_undo_stack.append(info)


func _run_batch(args: Dictionary) -> Dictionary:
	var registry: Object = registry_provider.call() if registry_provider.is_valid() else null
	if registry == null:
		return McpTool.error("Tool registry is not available.")
	var raw_steps: Variant = args.get("steps")
	if not raw_steps is Array or (raw_steps as Array).is_empty():
		return McpTool.error("steps must be a non-empty array of {tool, arguments} objects.")
	var steps := raw_steps as Array
	if steps.size() > MAX_STEPS:
		return McpTool.error("batch accepts at most %d steps (got %d)." % [MAX_STEPS, steps.size()])
	var dry_run := bool(args.get("dry_run", false))
	var parsed := _validate_steps(registry, steps)
	if not str(parsed.get("error", "")).is_empty():
		return McpTool.error(str(parsed.error))
	var normalized: Array = parsed.steps
	if dry_run:
		var lines: PackedStringArray = ["Dry run OK (%d steps validated, nothing executed):" % normalized.size()]
		for i in normalized.size():
			var step: Dictionary = normalized[i]
			lines.append("%d. godot.%s" % [i + 1, str(step.tool)])
		return McpTool.text("\n".join(lines))
	return await _execute_steps(registry, normalized)


func _validate_steps(registry: Object, steps: Array) -> Dictionary:
	var normalized: Array = []
	for i in steps.size():
		var item: Variant = steps[i]
		if not item is Dictionary:
			return {"error": "Step %d must be an object with `tool` and optional `arguments`." % (i + 1)}
		var step := item as Dictionary
		var name := str(step.get("tool", "")).strip_edges().trim_prefix("godot.")
		if name.is_empty():
			return {"error": "Step %d is missing `tool`." % (i + 1)}
		if name in FORBIDDEN_TOOLS:
			return {"error": "Step %d: `godot.%s` cannot be called inside batch." % [i + 1, name]}
		var tool: McpTool = registry.call(&"get_tool", name)
		if tool == null:
			return {"error": "Step %d: unknown tool `%s`." % [i + 1, name]}
		var raw_args: Variant = step.get("arguments", {})
		if raw_args != null and not raw_args is Dictionary:
			return {"error": "Step %d (`%s`): `arguments` must be an object." % [i + 1, name]}
		var step_args: Dictionary = raw_args if raw_args is Dictionary else {}
		var invalid := tool.validate(step_args)
		if not invalid.is_empty():
			return {"error": "Step %d (`%s`): %s" % [i + 1, name, invalid]}
		normalized.append({"tool": name, "arguments": step_args})
	return {"steps": normalized, "error": ""}


func _execute_steps(registry: Object, steps: Array) -> Dictionary:
	var caller := str(registry.get(&"current_caller"))
	var summary: PackedStringArray = []
	_undo_stack.clear()
	_recording = true
	for i in steps.size():
		var step: Dictionary = steps[i]
		var name := str(step.tool)
		var res: Dictionary = await registry.call(&"call_tool", name, step.arguments, caller)
		if bool(res.get("isError", false)):
			_recording = false
			var rollback_note := _rollback()
			var err_text := _first_text(res)
			return McpTool.error("Batch failed at step %d/%d (`godot.%s`): %s\n%s" % [i + 1, steps.size(), name, err_text, rollback_note])
		summary.append("%d. godot.%s: %s" % [i + 1, name, _first_text(res).get_slice("\n", 0)])
	_recording = false
	_undo_stack.clear()
	return McpTool.text("Batch completed (%d/%d steps):\n%s" % [steps.size(), steps.size(), "\n".join(summary)])


func _rollback() -> String:
	var count := _undo_stack.size()
	if count == 0:
		return "Rollback: no prior undoable scene edits to revert."
	var reverted := 0
	var warnings: PackedStringArray = []
	for i in range(count - 1, -1, -1):
		var reason: String = str(undo_step.call(_undo_stack[i])) if undo_step.is_valid() else "undo handler unavailable"
		if reason.is_empty():
			reverted += 1
		else:
			warnings.append(reason)
	_undo_stack.clear()
	if warnings.is_empty():
		return "Rollback: reverted %d prior scene edit(s)." % reverted
	return "Rollback: reverted %d/%d scene edit(s) (warnings: %s)." % [reverted, count, "; ".join(warnings)]


static func _first_text(result: Dictionary) -> String:
	for block: Variant in result.get("content", []):
		if block is Dictionary and block.get("type") == "text":
			return str(block.get("text", ""))
	return ""
