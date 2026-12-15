extends "test_case.gd"
## godot.execute (ejecución por código): la whitelist del traductor, la ejecución con las tools del
## registro, los topes y la lista del modo código.

const ToolRegistry := preload("res://addons/anvil_mcp/mcp/tool_registry.gd")
const McpTool := preload("res://addons/anvil_mcp/common/mcp/mcp_tool.gd")
const ToolGroups := preload("res://addons/anvil_mcp/common/mcp/tool_groups.gd")
const ExecuteTools := preload("res://addons/anvil_mcp/mcp/tools/execute_tools.gd")
const CodeSandbox := preload("res://addons/anvil_mcp/mcp/code_sandbox.gd")


func _make_registry() -> Dictionary:
	var registry := ToolRegistry.new()
	var weak_registry: WeakRef = weakref(registry)
	var log: Array[String] = []
	var execute := ExecuteTools.new()
	execute.registry_provider = func() -> Object: return weak_registry.get_ref() as Object
	registry.register(McpTool.create("echo", ToolGroups.GROUP_READ, "Echoes. More text.",
		{"text": {"type": "string"}}, PackedStringArray(["text"]),
		func(args: Dictionary) -> Dictionary:
			log.append(str(args.text))
			return McpTool.text("echo " + str(args.text))))
	registry.register(McpTool.create("data", ToolGroups.GROUP_READ, "JSON data.", {}, PackedStringArray(),
		func(_args: Dictionary) -> Dictionary: return McpTool.text("{\"nodes\": [\"A\", \"B\", \"C\"]}")))
	registry.register(McpTool.create("fail", ToolGroups.GROUP_EDIT_SCENE, "Fails.", {}, PackedStringArray(),
		func(_args: Dictionary) -> Dictionary:
			log.append("fail")
			return McpTool.error("boom")))
	registry.register(McpTool.create("extra", ToolGroups.GROUP_READ, "An extended one.", {}, PackedStringArray(),
		func(_args: Dictionary) -> Dictionary: return McpTool.text("x")))
	registry.mark_extended(PackedStringArray(["extra"]))
	registry.register_provider(execute)
	return {"registry": registry, "log": log}


func _text(result: Dictionary) -> String:
	var texts: PackedStringArray = []
	for block: Dictionary in result.content:
		texts.append(str(block.get("text", "")))
	return "\n".join(texts)


func test_translator_rejects_escapes() -> void:
	for code: String in [
		"OS.execute(\"rm\", [])",
		"var x = load(\"res://a.gd\")",
		"self.free()",
		"var f = 1\nf()",
		"var _t = 1",
		"_failed = \"\"",
		"while true:\n\tpass",
		"var f = func(): return 1",
		"var x = \"a\".repeat(1000000000)",
		"var d = {}\nd.call(\"free\")",
		"var n = $Node",
		"@warning_ignore(\"x\")",
		"var x = 1; OS.alert(\"x\")",
		"var r = 1\nvar s = r\"a\\\" + OS.get_name() + \"\"",
		"var s = \"\"\"\nOS.alert(\"x\")\n\"\"\"",
		"var x = JSON.new()",
		"var x = String.num(1)",
		"var j = JSON",
		"var x = godot",
		"var x = Engine.get_main_loop()",
		"var x = ClassDB.instantiate(\"Node\")",
		"if true: var y = 1",
		"for i in range(3): for j in range(3): pass",
		"var é = 1",
	]:
		assert_true(CodeSandbox.translate(code).has("error"), "rechaza: %s" % code)


func test_translator_accepts_the_subset() -> void:
	var code := "var found = []\nfor path in [\"a\", \"b\"]:\n    var text = godot.echo({\"text\": path})\n    if text.contains(\"a\") and not path in found:\n        found.append(path)\n    elif len(path) > 5:\n        break\nprint(\"n:\", found.size())\nreturn {\"found\": found, \"pi\": PI, \"n\": int(\"3\"), \"j\": JSON.stringify([1])}"
	var translated := CodeSandbox.translate(code)
	assert_false(translated.has("error"), str(translated.get("error", "")))
	assert_true(str(translated.get("source", "")).contains("(await _t(\"echo\", {\"text\": path}))"), "godot.x pasa por _t")
	assert_true(str(translated.get("source", "")).contains("for path in _it("), "el for itera sobre una copia")
	var script := GDScript.new()
	script.source_code = str(translated.source)
	assert_eq(script.reload(), OK, "el script generado compila")


func test_runs_tools_and_returns_only_the_output() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var result := await registry.call_tool("execute", {"code": "var names = godot.data()[\"nodes\"]\nvar out = []\nfor n in names:\n\tout.append(godot.echo({\"text\": n}))\nprint(out.size())\nreturn out"})
	assert_false(bool(result.isError), _text(result))
	assert_eq(env.log, ["A", "B", "C"], "llama a las tools en orden")
	assert_true(_text(result).contains("Returned: [\"echo A\",\"echo B\",\"echo C\"]"), _text(result))
	assert_true(_text(result).contains("<untrusted nonce="), "la salida va en un sobre")


func test_a_failing_tool_stops_the_run() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var result := await registry.call_tool("execute", {"code": "godot.echo({\"text\": \"a\"})\ngodot.fail()\ngodot.echo({\"text\": \"b\"})\nreturn 1"})
	assert_true(bool(result.isError), "falla si falla una tool")
	assert_eq(env.log, ["a", "fail"], "lo que sigue a la tool que falló no corre")
	assert_true(_text(result).contains("godot.fail failed") and _text(result).contains("boom"), _text(result))


func test_permission_applies_to_each_call() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var asked: Array[String] = []
	registry.authorizer = func(group: String, title: String, _description: String) -> bool:
		asked.append(title)
		return group == ToolGroups.GROUP_READ
	var result := await registry.call_tool("execute", {"code": "godot.echo({\"text\": \"a\"})\ngodot.fail()"})
	assert_true(bool(result.isError), "un permiso negado corta la corrida")
	assert_eq(env.log, ["a"], "la tool sin permiso no corrió")
	assert_true(asked.has("godot.fail"), "pidió permiso para la tool de adentro")


func test_runtime_and_compile_errors_and_limits() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	var runtime := await registry.call_tool("execute", {"code": "var x = null\nreturn x.size()"})
	assert_true(bool(runtime.isError) and _text(runtime).contains("Line 2"), _text(runtime))
	var compile := await registry.call_tool("execute", {"code": "var x = = 1"})
	assert_true(bool(compile.isError) and _text(compile).contains("does not compile"), _text(compile))
	var loops := await registry.call_tool("execute", {"code": "var n = 0\nfor i in range(1000):\n\tfor j in range(1000):\n\t\tn += 1\nreturn n"})
	assert_true(bool(loops.isError) and _text(loops).contains("iterations"), _text(loops))
	var nested := await registry.call_tool("execute", {"code": "godot.execute({\"code\": \"return 1\"})"})
	assert_true(bool(nested.isError), "execute no se llama a sí mismo")
	var growing := await registry.call_tool("execute", {"code": "var a = [1]\nfor x in a:\n\ta.append(x)\nreturn a.size()"})
	assert_true(_text(growing).contains("Returned: 2"), "el for recorre una copia: %s" % _text(growing))


func test_code_mode_lists_execute_and_methods() -> void:
	var env := _make_registry()
	var registry: ToolRegistry = env.registry
	registry.code_mode = true
	var listed := registry.list()
	assert_eq(listed.map(func(tool: Dictionary) -> String: return tool.name), ["execute", "methods"], "solo execute y methods")
	var description := str(listed[0].description)
	assert_true(description.contains("- echo(text): Echoes.") and not description.contains("- extra("), description)
	var methods := _text(await registry.call_tool("methods", {}))
	assert_true(methods.contains("extra") and methods.contains("inside godot.execute"), methods)
	registry.code_mode = false
	assert_true(registry.list().map(func(tool: Dictionary) -> String: return tool.name).has("echo"), "sin modo código vuelve la lista")
