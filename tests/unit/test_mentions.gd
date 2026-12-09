extends "test_case.gd"
## Menciones que traen contexto (m11-08): @errors, @output, @game y @docs:Clase.

const AgentDock := preload("res://addons/forge_agent/ui/dock/agent_dock.gd")
const ToolRegistry := preload("res://addons/anvil_mcp/mcp/tool_registry.gd")
const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")


## m13-29: la línea de una máquina en el tooltip del encabezado.
func test_machine_line() -> void:
	assert_eq(AgentDock.machine_line("Game", "running", 12), "Game: running · 12 s", "máquina, estado y antigüedad")
	assert_eq(AgentDock.machine_line("Game", "no game launched", -1), "Game: no game launched", "sin antigüedad")


func test_special_mentions_in() -> void:
	var found := AgentDock.special_mentions_in("why @errors? see @game and @docs:CharacterBody2D, again @errors")
	assert_eq(found.map(func(m: Dictionary) -> String: return "%s|%s|%s" % [m.token, m.kind, m.arg]),
		["errors|errors|", "game|game|", "docs:CharacterBody2D|docs|CharacterBody2D"], "sin repetir, con la clase")
	assert_eq(AgentDock.special_mentions_in("mail me@errors.com, @Player/errors, @output_node"), [], "ni un mail ni un nodo que se llama parecido")
	assert_eq(AgentDock.special_mentions_in("@output").size(), 1, "al principio")
	var session := AgentDock.special_mentions_in("seguí lo de @session:3f2a91bc y @session:3f2a91bc")
	assert_eq(session.map(func(m: Dictionary) -> String: return "%s|%s|%s" % [m.token, m.kind, m.arg]), ["session:3f2a91bc|session|3f2a91bc"], "m11-29: @session:<id>, sin repetir")
	assert_eq(AgentDock.special_mention_options().map(func(o: Dictionary) -> String: return o.insert), ["errors", "output", "game", "docs:"], "en el menú de @")


## Revisión m13-12-26 (#30): el prompt de «Fix with the agent» trae el error del juego tal cual; si el
## error dice «@game» no tiene que ir a buscar el árbol del juego como si lo hubiera pedido el usuario.
func test_harness_prompts_are_not_expanded() -> void:
	var run_error_watcher: GDScript = load("res://addons/forge_agent/editor/run_error_watcher.gd")
	var harness_prompts: GDScript = load("res://addons/forge_agent/session/harness_prompts.gd")
	var label: String = harness_prompts.RUN_ERROR
	var text: String = run_error_watcher.prompt({"breaked": true, "reason": "Invalid call on @game and @errors", "lines": PackedStringArray(["#1 [game/error] res://a.gd:3 — see @output"]), "count": 1})
	assert_true(text.contains("@game") and AgentDock.special_mentions_in(text).size() == 3, "el error trae las menciones · " + text)
	assert_eq(AgentDock.mentions_to_expand(text, label), [], "con la etiqueta del harness, ninguna se expande")
	assert_eq(AgentDock.mentions_to_expand("look at @game", "").size(), 1, "lo que escribió el usuario sí")
	var controller: Object = (load("res://addons/forge_agent/session/session_controller.gd") as GDScript).new()
	controller.label_prompt(text, label)
	assert_eq(AgentDock.mentions_to_expand(text, controller.prompt_label(text)), [], "la etiqueta sale del controller, como en _send_with_mentions")


func test_run_for_user() -> void:
	var registry := ToolRegistry.new()
	var tool := McpTool.create("probe", "diagnostics", "probe", {}, [], func(_args: Dictionary) -> String: return "3 errors")
	registry.register(tool)
	registry.authorizer = func(_group: String, _title: String, _description: String) -> bool: return false
	assert_eq(await registry.run_for_user("probe", {}), "3 errors", "sin pedir permiso")
	assert_eq(await registry.run_for_user("missing", {}), "", "una tool que no existe")


## m11-99: @changes, @commit:<sha> y @terminal:<id>.
func test_git_and_terminal_mentions() -> void:
	var found := AgentDock.special_mentions_in("see @changes, @commit:3f2a91b and @terminal:term-1; not @commit:--exec or @commit:xyz")
	assert_eq(found.map(func(m: Dictionary) -> String: return "%s|%s" % [m.kind, m.arg]), ["changes|", "commit|3f2a91b", "terminal|term-1"], "solo un sha hexadecimal llega a git")
	if OS.execute("git", ["--version"]) != 0:
		return
	const AddonUpdater := preload("res://addons/forge_anvil_common/core/addon_updater.gd")
	const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
	const SessionController := preload("res://addons/forge_agent/session/session_controller.gd")
	var root := ProjectSettings.globalize_path("user://unit_tests/git_mentions")
	AddonUpdater._remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	var file := FileAccess.open(root.path_join("a.gd"), FileAccess.WRITE)
	file.store_string("one\n")
	file.close()
	for args: Array in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "First commit"]]:
		OS.execute("git", PackedStringArray(["-C", root]) + PackedStringArray(args))
	file = FileAccess.open(root.path_join("a.gd"), FileAccess.WRITE)
	file.store_string("two\n")
	file.close()
	var dock := AgentDock.new()
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.cwd = root
	dock.set(&"_model", model)
	dock.set(&"_controller", controller)
	var changes: String = await dock.call(&"_git_or_terminal_context", "changes", "")
	assert_true(changes.contains("-one") and changes.contains("+two"), "@changes trae el diff sin commitear: " + changes.left(200))
	var output := []
	OS.execute("git", ["-C", root, "rev-parse", "--short", "HEAD"], output)
	var commit: String = await dock.call(&"_git_or_terminal_context", "commit", str(output[0]).strip_edges())
	assert_true(commit.contains("First commit") and commit.contains("+one"), "@commit trae mensaje y diff: " + commit.left(200))
	model.set_terminal_output("t1", "built ok", 0)
	assert_eq(model.terminal_ids(), PackedStringArray(["t1"]), "los terminales de la sesión")
	var terminal: String = await dock.call(&"_git_or_terminal_context", "terminal", "t1")
	assert_true(terminal.contains("built ok") and terminal.contains("exit code 0"), "@terminal trae la salida: " + terminal)
	dock.free()
	AddonUpdater._remove_tree(root)
