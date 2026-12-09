@tool
extends RefCounted
## Verificación de M3 dentro del editor: llama a cada tool godot.* por HTTP real contra el server
## del plugin, con la escena de prueba tests/fixtures/main_fixture.tscn abierta, y prueba el shim
## stdio. Devuelve la lista de fallas (vacía si todo anduvo).

const AgentProcess := preload("res://addons/forge_anvil_common/transport/agent_process.gd")
const StdioShimInstaller := preload("res://addons/forge_anvil_common/mcp/stdio_shim_installer.gd")
const SERVER_SCRIPT := "res://addons/forge_anvil_common/mcp/mcp_server.gd"
const FIXTURE_SCENE := "res://tests/fixtures/main_fixture.tscn"
const VIEWS_SCENE := "res://tests/fixtures/camera_views.tscn"
const BAD_SCRIPT := "res://tests/tmp/mcp_bad_script.gd"
const IMAGE_FIXTURE := "res://tests/tmp/mcp_size.png"
const GOOD_SCRIPT := "res://tests/fixtures/fixture_player.gd"
const TIMEOUT_MS := 90000

var failures: PackedStringArray = []
var _tree: SceneTree
var _server: Node
var _session_id: String = ""
var _next_id: int = 1


func run(tree: SceneTree) -> PackedStringArray:
	_tree = tree
	for node: Node in tree.root.find_children("*", "Node", true, false):
		if node.get_script() and (node.get_script() as Script).resource_path == SERVER_SCRIPT:
			_server = node
	if _server == null or not _server.call(&"is_listening"):
		failures.append("el server MCP no está escuchando")
		return failures
	print("[mcp-check] server en ", _server.call(&"url"))
	EditorInterface.open_scene_from_path(FIXTURE_SCENE)
	await tree.create_timer(1.0).timeout
	var root := EditorInterface.get_edited_scene_root()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(root.get_node("Player"))
	var file := FileAccess.open(BAD_SCRIPT, FileAccess.WRITE)
	file.store_string("extends Node\n\nfunc _ready() -> void:\n\tprint(undefined_thing)\n")
	file.close()

	var init: Dictionary = await _rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "mcp-check", "version": "1"}})
	_expect(init.has("result"), "initialize")
	var list: Dictionary = await _rpc("tools/list", {})
	var names: PackedStringArray = []
	for tool: Dictionary in list.get("result", {}).get("tools", []):
		names.append(tool.name)
	print("[mcp-check] tools: ", ", ".join(names))
	for expected: String in ["project_info", "list_files", "scene_tree", "get_node", "editor_state", "get_errors", "validate_scripts", "capture_editor_viewport", "add_nodes", "run_scene", "project_map", "methods", "run", "restart_editor"]:
		_expect(expected in names, "tools/list incluye %s" % expected)
	# Compacto por defecto (D56): las extendidas se descubren con methods y se llaman con run.
	for extended: String in ["class_info", "search_api", "tilemap_set_cells", "animation_create", "create_resource", "move_file", "dependencies", "set_input_action", "game_get", "build_extension", "test_extension", "install_extension"]:
		_expect(not extended in names, "tools/list compacto no trae %s" % extended)
	print("[mcp-check] tools/list: %d tools, %d chars" % [names.size(), JSON.stringify(list.get("result", {}).get("tools", [])).length()])
	var methods := await _call_text("methods", {})
	_expect(methods.contains("- class_info(") and methods.contains("- tilemap_set_cells(") and methods.contains("- game_wait(") and methods.contains("- build_extension(") and methods.contains("- test_extension(") and methods.contains("- install_extension(") and methods.contains("- dependencies("), "methods lista las extendidas")
	# m11-84: las instructions del server mandan a estas tools en lugar de la shell; todas existen.
	var instructions := str(init.get("result", {}).get("instructions", ""))
	for alternative: String in ["find_in_files", "find_symbols", "find_references", "read_function", "list_files", "dependencies", "scene_tree", "get_node", "get_output", "get_errors", "run_tests", "editor_wait", "move_file", "copy_file", "delete_file"]:
		_expect(instructions.contains(alternative), "instructions nombra %s" % alternative)
		_expect(alternative in names or methods.contains("- %s(" % alternative), "%s, que nombran las instructions, existe" % alternative)
	# editor_wait en el editor real: el editor queda libre, y un archivo escrito después de empezar.
	var idle := await _call_text("editor_wait", {"idle": true, "seconds": 30})
	_expect(idle.begins_with("The editor is idle"), "editor_wait idle · " + idle)
	var probe := "res://tests/tmp/editor_wait_check.txt"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(probe))
	_tree.create_timer(0.5).timeout.connect(func() -> void: FileAccess.open(probe, FileAccess.WRITE).store_string("ok"))
	var waited := await _call_text("editor_wait", {"file": probe, "seconds": 10})
	_expect(waited.begins_with(probe + " was written"), "editor_wait file · " + waited)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(probe))
	await _check_import_model()
	# Pide permiso como project (no se llama: nadie contesta la tarjeta acá); el caso sin proyecto de
	# prueba aparte está en test_native_install.
	var install := await _call_text("methods", {"method": "install_extension"})
	_expect(install.contains("permission group project") and install.contains("\"gdextension\""), "install_extension: grupo project y su schema · " + install.left(200))
	var detail := await _call_text("methods", {"method": "search_api"})
	_expect(detail.contains("\"query\"") and detail.contains("read"), "methods con method: schema y grupo")
	var via_run := await _call_text("run", {"method": "class_info", "params": {"class": "Timer", "member": "one_shot"}})
	_expect(via_run.contains("one_shot"), "run llama un método extendido · " + via_run.left(200))
	var direct := await _call_text("class_info", {"class": "Timer", "member": "wait_time"})
	_expect(direct.contains("wait_time"), "por su nombre sigue andando")

	var info := await _call_text("project_info", {})
	_expect(info.contains("Godot 4.") and info.contains("Autoloads"), "project_info")
	var files := await _call_text("list_files", {"path": "res://tests/fixtures", "pattern": "*.tscn"})
	_expect(files.contains("main_fixture.tscn  (PackedScene)") and not files.contains(".gd"), "list_files con pattern")
	# Tamaño de imágenes (m11-76): una PNG que el sistema de archivos del editor ya conoce.
	Image.create(48, 20, false, Image.FORMAT_RGBA8).save_png(IMAGE_FIXTURE)
	EditorInterface.get_resource_filesystem().update_file(IMAGE_FIXTURE)
	var images := await _call_text("list_files", {"path": "res://tests/tmp", "pattern": "mcp_size.png"})
	_expect(images.contains("mcp_size.png  (") and images.contains(", 48x20)"), "list_files con el tamaño de la imagen: %s" % images)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(IMAGE_FIXTURE))
	EditorInterface.get_resource_filesystem().update_file(IMAGE_FIXTURE)
	var tree_text := await _call_text("scene_tree", {})
	print("[mcp-check] scene_tree:\n", tree_text)
	_expect(tree_text.contains("5 nodes"), "scene_tree cuenta 5 nodos")
	_expect(tree_text.contains("Player (CharacterBody2D)") and tree_text.contains("speed=300") and tree_text.contains("groups=[player]"), "scene_tree: tipo, propiedad exportada y grupo")
	_expect(tree_text.contains("position=Vector2(100, 50)"), "scene_tree: propiedad no default")
	_expect(not tree_text.contains("wait_time=1"), "scene_tree: sin defaults")
	var shallow := await _call_text("scene_tree", {"scene": FIXTURE_SCENE, "depth": 0})
	_expect(shallow.contains("showing 1"), "scene_tree con depth 0")
	var node := await _call_text("get_node", {"node_path": "Timer"})
	_expect(node.contains("timeout → Player::_on_timer_timeout") and node.contains("wait_time = 2"), "get_node: conexión y propiedades")
	var missing: Dictionary = await _call("get_node", {"node_path": "Nope"})
	_expect(missing.get("isError", false) and _text(missing).contains("Player"), "get_node inexistente: error con sugerencias")
	_expect(_text(missing).contains("children of the root: <untrusted nonce=\""), "get_node inexistente: los nombres en sobre (revisión next2 #18) · " + _text(missing))
	var state := await _call_text("editor_state", {})
	_expect(state.contains("main_fixture.tscn") and state.contains("Player (CharacterBody2D)"), "editor_state: escena y selección")
	_expect(state.contains("\nInspector: "), "editor_state: la línea del Inspector (m11-77) · " + state)
	_expect(state.begins_with("<untrusted nonce=\""), "editor_state en sobre (revisión next2 #18) · " + state.left(80))
	# m11-26: sin focus rankea hacia lo abierto en el editor; el índice se arma en un worker.
	var map_started := Time.get_ticks_msec()
	var map_text := await _call_text("project_map", {"max_tokens": 800})
	print("[mcp-check] project_map (%d ms):\n" % (Time.get_ticks_msec() - map_started), map_text.left(1500))
	_expect(map_text.contains("Ranked toward what is open in the editor: %s" % FIXTURE_SCENE) and map_text.contains("res://tests/fixtures/fixture_player.gd · script"), "project_map: hacia la escena abierta, con el script de su jugador")
	var timer_api := await _call_text("class_info", {"class": "Timer"})
	_expect(timer_api.contains("start(time_sec: float = -1") and timer_api.contains("A countdown timer."), "class_info: firma y descripción del caché del editor")
	var script_api := await _call_text("class_info", {"class": "Status"})
	_expect(script_api.contains("Project class_name, script res://tests/fixtures/global_names/status.gd"), "class_info: class_name del proyecto")
	var found := await _call_text("search_api", {"query": "move and slide"})
	_expect(found.contains("CharacterBody2D.move_and_slide("), "search_api")

	var marker := "mcp-check-marker-%d" % Time.get_ticks_msec()
	var before := await _call_text("get_errors", {})
	var mark := int(before.get_slice("mark: ", 1).get_slice(" ", 0))
	push_error(marker)
	await _tree.create_timer(0.3).timeout  # margen para que el Logger reciba el error
	var errors := await _call_text("get_errors", {"since": mark})
	var again := await _call_text("get_errors", {"since": int(errors.get_slice("mark: ", 1).get_slice(" ", 0))})
	_expect(not again.contains(marker), "get_errors no repite lo anterior a la marca")
	var validation := await _call_text("validate_scripts", {"paths": [BAD_SCRIPT, GOOD_SCRIPT]})
	print("[mcp-check] validate_scripts:\n", validation)
	_expect(validation.contains("1 with errors") and validation.contains("line 4") and validation.contains("undefined_thing"), "validate_scripts")
	var capture: Dictionary = await _call("capture_editor_viewport", {"which": "2d"})
	var has_image := false
	for block: Dictionary in capture.get("content", []):
		has_image = has_image or block.get("type") == "image"
	_expect(has_image and not capture.get("isError", true), "capture_editor_viewport 2d")
	var bad_args: Dictionary = await _call("capture_editor_viewport", {"which": "4d"})
	_expect(bad_args.get("isError", false), "enum inválido → isError")
	await _check_editor_views()
	await _check_model_recipe()

	# Validadores (m14-04), por godot.run como los demás métodos extendidos.
	var physics := await _call_text("run", {"method": "validate_physics", "params": {"scene": FIXTURE_SCENE}})
	_expect(physics.contains(FIXTURE_SCENE) and physics.contains("bodies/areas"), "validate_physics · " + physics.left(300))
	_expect(RegEx.create_from_string("\\d+ problems?:").search(physics) == null or physics.contains(":\n<untrusted nonce=\""), "validate_physics: la lista de problemas en sobre (revisión next2 #18) · " + physics.left(300))
	var tilemap := await _call_text("run", {"method": "validate_tilemap", "params": {}})
	_expect(tilemap.contains("TileMapLayer"), "validate_tilemap · " + tilemap.left(300))
	var structure := await _call_text("run", {"method": "validate_scene", "params": {"scenes": [FIXTURE_SCENE, "res://no/such.tscn"]}})
	_expect(structure.begins_with(FIXTURE_SCENE) and structure.contains("error"), "validate_scene · " + structure.left(300))
	_expect(structure.contains("res://no/such.tscn · The scene res://no/such.tscn does not exist."), "validate_scene: una ruta mala es una línea, no corta las demás · " + structure.left(400))
	var open_scene := await _call_text("run", {"method": "validate_scene", "params": {}})
	_expect(open_scene.begins_with(FIXTURE_SCENE), "validate_scene sin argumentos: la abierta · " + open_scene.left(300))

	# Errores nuevos en la respuesta siguiente (m14-02): un script roto que el editor carga.
	await _call_text("editor_state", {})
	var broken := FileAccess.open(BAD_SCRIPT, FileAccess.WRITE)
	broken.store_string("extends Node\n\nfunc _ready() -> void:\n\tvar x := \n")
	broken.close()
	ResourceLoader.load(BAD_SCRIPT, "", ResourceLoader.CACHE_MODE_IGNORE)
	await _tree.create_timer(0.3).timeout
	var after := await _call_text("editor_state", {})
	_expect(after.contains("New in the editor since your previous godot.* call") and after.contains("mcp_bad_script.gd"), "editor_state trae el error nuevo · " + after.right(300))
	var once := await _call_text("editor_state", {})
	_expect(not once.contains("New in the editor since"), "el aviso sale una sola vez")

	await _check_diagnostic_report()
	await _check_shim()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(BAD_SCRIPT))
	return failures


## m11-80: «Copy diagnostic report…» del menú ⋯ del dock y del Agent Log, después de las llamadas de este
## check: ve la conexión MCP y las tools, sin la ruta del proyecto ni el nombre del cliente.
## m11-85: import_model en el editor real con un GLB armado a mano (un triángulo): lo valida, lo copia,
## espera el import y devuelve el AABB; uno roto no se copia. Desde res:// (una carpeta con
## .gdignore): desde afuera pide permiso como la shell y acá nadie contesta la tarjeta.
func _check_import_model() -> void:
	var Fixtures: Script = load("res://tests/unit/test_model_validator.gd")
	var source_dir := "res://tests/tmp/import_model_src"
	var target_dir := "res://tests/tmp/import_model"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(source_dir))
	FileAccess.open(source_dir.path_join(".gdignore"), FileAccess.WRITE).store_string("")
	for path: String in [target_dir + "/tri.glb", target_dir + "/tri.glb.import", target_dir + "/broken.glb"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var good := FileAccess.open(source_dir.path_join("tri.glb"), FileAccess.WRITE)
	good.store_buffer(Fixtures.glb(Fixtures.triangle(), Fixtures.positions()))
	good.close()
	var imported := await _call_text("run", {"method": "import_model", "params": {"from": source_dir.path_join("tri.glb"), "to": target_dir}})
	_expect(imported.begins_with("Imported %s/tri.glb" % target_dir) and imported.contains("1 nodes, 1 meshes"), "import_model importa · " + imported)
	_expect(imported.contains("AABB: position (0.000, 0.000, 0.000), size (1.000, 1.000, 0.000)"), "import_model: AABB del modelo instanciado · " + imported)
	_expect(imported.contains("preview_model"), "import_model sugiere preview_model · " + imported)
	_expect(ResourceLoader.load(target_dir + "/tri.glb") is PackedScene, "import_model: queda importado como escena")
	var again: Dictionary = await _call("run", {"method": "import_model", "params": {"from": source_dir.path_join("tri.glb"), "to": target_dir}})
	_expect(again.get("isError", false) and _text(again).contains("replace: true"), "import_model no pisa sin replace · " + _text(again))
	var doc: Dictionary = Fixtures.triangle()
	doc.nodes = [{"children": [0]}]
	var bad := FileAccess.open(source_dir.path_join("broken.glb"), FileAccess.WRITE)
	bad.store_buffer(Fixtures.glb(doc, Fixtures.positions()))
	bad.close()
	var refused: Dictionary = await _call("run", {"method": "import_model", "params": {"from": source_dir.path_join("broken.glb"), "to": target_dir}})
	_expect(refused.get("isError", false) and _text(refused).contains("node hierarchy has a cycle"), "import_model rechaza un GLB con ciclos · " + _text(refused))
	_expect(not FileAccess.file_exists(target_dir + "/broken.glb"), "import_model: el rechazado no se copia")
	await _check_preview_model(target_dir + "/tri.glb")


## m11-87: preview_model dibuja el triángulo importado en su mundo propio (de frente se ve: hay
## píxeles que no son el fondo), y una escena con scripts no se instancia.
func _check_preview_model(model: String) -> void:
	var ModelPreview: Script = load("res://addons/forge_anvil_common/mcp/model_preview.gd")
	var result: Dictionary = await _call("run", {"method": "preview_model", "params": {"path": model, "angles": 2}})
	var images: Array = result.get("content", []).filter(func(block: Dictionary) -> bool: return block.get("type") == "image")
	_expect(not result.get("isError", false) and images.size() == 2, "preview_model: dos vistas · " + _text(result).left(300))
	_expect(_text(result).contains("size (1.000, 1.000, 0.000)"), "preview_model: el tamaño del modelo · " + _text(result).left(300))
	if not images.is_empty():
		var image := Image.new()
		image.load_png_from_buffer(Marshalls.base64_to_raw(str(images[0].data)))
		var background: Color = image.get_pixel(0, 0)
		var drawn := 0
		for y in range(0, image.get_height(), 8):
			for x in range(0, image.get_width(), 8):
				if not image.get_pixel(x, y).is_equal_approx(background):
					drawn += 1
		_expect(image.get_size() == ModelPreview.PREVIEW_SIZE, "preview_model: vista de %s · %s" % [ModelPreview.PREVIEW_SIZE, image.get_size()])
		_expect(drawn > 20, "preview_model: el modelo se ve de frente (%d muestras que no son el fondo)" % drawn)
	var scripted: Dictionary = await _call("run", {"method": "preview_model", "params": {"path": "res://tests/fixtures/debug_fixture.tscn"}})
	_expect(scripted.get("isError", false) and _text(scripted).contains("has scripts"), "preview_model: una escena con scripts no · " + _text(scripted))
	var stages := _tree.root.find_children("PreviewModelStage", "SubViewport", true, false)
	await _tree.process_frame
	_expect(_tree.root.find_children("PreviewModelStage", "SubViewport", true, false).is_empty(), "preview_model: no deja su mundo en el árbol (%d)" % stages.size())
	await _check_model_card(model)


## Muestras de `image` que no son del color de su esquina (el fondo).
func _drawn_samples(image: Image) -> int:
	var background: Color = image.get_pixel(0, 0)
	var drawn := 0
	for y in range(0, image.get_height(), 4):
		for x in range(0, image.get_width(), 4):
			if not image.get_pixel(x, y).is_equal_approx(background):
				drawn += 1
	return drawn


## m11-89: la tarjeta 3D del chat dibuja el triángulo importado, orbitar cambia lo que se ve, fuera
## del área visible no se dibuja, Ampliar la lleva a una ventana y la trae de vuelta, y al liberarse
## no queda su mundo en el árbol ni en el grupo de las vivas.
func _check_model_card(model: String) -> void:
	var ModelCard: Script = load("res://addons/forge_agent/ui/dock/entries/model_card.gd")
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(40, 40)
	scroll.size = Vector2(420, 300)
	EditorInterface.get_base_control().add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	var card: Control = ModelCard.new()
	card.call(&"setup", model, null, true)
	column.add_child(card)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 2000)
	column.add_child(spacer)
	for i in 6:
		await _tree.process_frame
	_expect(card.call(&"is_live"), "tarjeta 3D: carga el modelo importado · " + (card.get(&"_status") as Label).text)
	if not card.call(&"is_live"):
		scroll.queue_free()
		return
	var viewport: SubViewport = card.get(&"_viewport")
	var first := viewport.get_texture().get_image()
	var drawn := _drawn_samples(first)
	_expect(drawn > 20, "tarjeta 3D: se ve el modelo (%d muestras que no son el fondo, %s)" % [drawn, first.get_size()])
	_expect(viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED, "tarjeta 3D: dibujó una vez y quedó quieta (%d)" % viewport.render_target_update_mode)
	card.call(&"orbit", Vector2(-50, 20))
	for i in 4:
		await _tree.process_frame
	var turned := viewport.get_texture().get_image()
	_expect(turned.get_data() != first.get_data(), "tarjeta 3D: orbitar cambia lo que se ve")
	scroll.scroll_vertical = 1500
	await _tree.process_frame
	await _tree.process_frame
	card.call(&"orbit", Vector2(30, 0))
	for i in 4:
		await _tree.process_frame
	_expect(not card.call(&"is_on_screen") and viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED and card.get(&"_dirty"), "tarjeta 3D: fuera del área visible no se dibuja")
	scroll.scroll_vertical = 0
	for i in 4:
		await _tree.process_frame
	_expect(not card.get(&"_dirty"), "tarjeta 3D: al volver a verse dibuja lo pendiente")
	card.call(&"enlarge")
	await _tree.process_frame
	var dialog: AcceptDialog = card.get(&"_dialog")
	var container: Control = card.get(&"_container")
	_expect(dialog != null and dialog.visible and dialog.is_ancestor_of(container), "tarjeta 3D: Ampliar la abre en una ventana")
	if dialog:
		dialog.hide()
		await _tree.process_frame
		_expect((card.get(&"_screen") as Node).is_ancestor_of(container) and card.get(&"_dialog") == null, "tarjeta 3D: al cerrar la ventana vuelve a la tarjeta")
	scroll.queue_free()
	for i in 3:
		await _tree.process_frame
	_expect(_tree.root.find_children("ModelCardWorld", "SubViewport", true, false).is_empty() and _tree.get_nodes_in_group(ModelCard.LIVE_GROUP).is_empty(), "tarjeta 3D: liberada, no queda su mundo")


func _check_diagnostic_report() -> void:
	if not EditorInterface.is_plugin_enabled("forge_agent"):
		return  # el informe es del dock del agente: con AnvilMcp solo (check alone-anvil) no hay
	var home := OS.get_environment("HOME") if not OS.get_environment("HOME").is_empty() else OS.get_environment("USERPROFILE")
	for script_path: String in ["res://addons/forge_agent/ui/dock/agent_dock.gd", "res://addons/forge_agent/ui/log_panel/agent_log_panel.gd"]:
		var owner: Node = null
		for node: Node in _tree.root.find_children("*", "Control", true, false):
			if node.get_script() and (node.get_script() as Script).resource_path == script_path:
				owner = node
				break
		if owner == null:
			failures.append("informe de diagnóstico: no está %s" % script_path.get_file())
			continue
		var dialog: Window = owner.call(&"open_diagnostic_dialog")
		await _tree.process_frame
		var preview := str(dialog.call(&"preview_text")) if dialog else ""
		var where := script_path.get_file().get_basename()
		_expect(dialog != null and dialog.visible, "%s: abre el informe de diagnóstico" % where)
		_expect(preview.contains("\"agent_connected\": true") and preview.contains("\"schema_version\": 1") and preview.contains("\"server_listening\": true"), "%s: el informe ve el MCP · %s" % [where, preview.left(600)])
		_expect(not preview.contains(ProjectSettings.globalize_path("res://").trim_suffix("/")) and (home.is_empty() or not preview.contains(home)) and not preview.contains("mcp-check"), "%s: sin rutas ni el nombre del cliente" % where)
		var copied: Array = []
		dialog.connect(&"copied", func(text: String) -> void: copied.append(text))
		dialog.emit_signal(&"confirmed")
		_expect(copied.size() == 1 and (DisplayServer.get_name() == "headless" or DisplayServer.clipboard_get().contains("\"schema_version\": 1")), "%s: Copiar lo deja en el portapapeles" % where)
		dialog.hide()
		await _tree.process_frame


## Shim stdio: initialize + tools/call por stdin, respuestas por stdout.
func _check_shim() -> void:
	var entry := StdioShimInstaller.server_entry("godot", _server.call(&"url"), _server.get(&"token"))
	if entry.is_empty():
		failures.append("shim: no se pudo instalar")
		return
	var env: Dictionary = {}
	for item: Dictionary in entry.env:
		env[item.name] = item.value
	var process := AgentProcess.new()
	var lines: Array[String] = []
	process.line_received.connect(func(line: String) -> void: lines.append(line))
	process.stderr_received.connect(func(line: String) -> void: print("[mcp-check] shim stderr: ", line))
	if not process.start(entry.command, PackedStringArray(entry.args), env):
		failures.append("shim: no arrancó: %s" % process.last_error())
		return
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "shim-check", "version": "1"}}}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "method": "notifications/initialized"}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "editor_state", "arguments": {}}}))
	var deadline := Time.get_ticks_msec() + 20000
	while lines.size() < 2 and Time.get_ticks_msec() < deadline:
		await _tree.process_frame
	process.stop()
	_expect(lines.size() == 2, "shim: dos respuestas (la notificación no responde): %d" % lines.size())
	if lines.size() == 2:
		var first: Variant = JSON.parse_string(lines[0])
		var second: Variant = JSON.parse_string(lines[1])
		_expect(first is Dictionary and first.get("id") == 1.0 and first.has("result"), "shim: initialize")
		_expect(second is Dictionary and str(second).contains("main_fixture.tscn"), "shim: tools/call")


func _call(tool_name: String, arguments: Dictionary) -> Dictionary:
	var reply: Dictionary = await _rpc("tools/call", {"name": tool_name, "arguments": arguments})
	if not reply.has("result"):
		failures.append("%s: sin result (%s)" % [tool_name, str(reply).left(200)])
		return {}
	return reply.result


func _call_text(tool_name: String, arguments: Dictionary) -> String:
	var result: Dictionary = await _call(tool_name, arguments)
	if result.get("isError", false):
		failures.append("%s devolvió error: %s" % [tool_name, _text(result)])
	return _text(result)


static func _text(result: Dictionary) -> String:
	var parts: PackedStringArray = []
	for block: Dictionary in result.get("content", []):
		if block.get("type") == "text":
			parts.append(str(block.text))
	return "\n".join(parts)


func _rpc(method: String, params: Dictionary) -> Dictionary:
	var body := JSON.stringify({"jsonrpc": "2.0", "id": _next_id, "method": method, "params": params})
	_next_id += 1
	var headers: PackedStringArray = ["Content-Type: application/json", "Authorization: Bearer " + str(_server.get(&"token"))]
	if not _session_id.is_empty():
		headers.append("Mcp-Session-Id: " + _session_id)
	var client := HTTPClient.new()
	client.connect_to_host("127.0.0.1", int(_server.call(&"port")))
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING] and Time.get_ticks_msec() < deadline:
		client.poll()
		await _tree.process_frame
	client.request(HTTPClient.METHOD_POST, "/mcp", headers, body)
	while client.get_status() == HTTPClient.STATUS_REQUESTING and Time.get_ticks_msec() < deadline:
		client.poll()
		await _tree.process_frame
	var data := PackedByteArray()
	while client.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < deadline:
		client.poll()
		data.append_array(client.read_response_body_chunk())
		await _tree.process_frame
	var response_headers := client.get_response_headers_as_dictionary()
	for key: String in response_headers:
		if key.to_lower() == "mcp-session-id":
			_session_id = str(response_headers[key])
	client.close()
	var parsed: Variant = JSON.parse_string(data.get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


func _expect(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)


## capture_editor_viewport desde otra cámara (m11-64), con la escena de m11-52: la caja roja frente a
## «Main», la verde frente a «Side» a 40 m. La vista del usuario no se mueve. Vuelve a la escena de antes.
func _check_editor_views() -> void:
	EditorInterface.open_scene_from_path(VIEWS_SCENE)
	for _frame in 5:
		await _tree.process_frame
	var editor_camera := EditorInterface.get_editor_viewport_3d(0).get_camera_3d()
	var before := editor_camera.global_transform
	var side: Dictionary = await _call("capture_editor_viewport", {"which": "3d", "camera": "Side"})
	_expect(_center_colors(side) == ["green"], "capture_editor_viewport camera: la verde desde «Side» · %s %s" % [_center_colors(side), _text(side)])
	var looking: Dictionary = await _call("capture_editor_viewport", {"which": "3d", "look_from": [0, 0, 3], "look_at": [0, 0, 0]})
	_expect(_center_colors(looking) == ["red"], "capture_editor_viewport look_from/look_at: la roja · %s" % [_center_colors(looking)])
	var around: Dictionary = await _call("capture_editor_viewport", {"which": "3d", "angles": 3, "look_at": [40, 0, 0], "distance": 4})
	_expect(_center_colors(around) == ["green", "green", "green"] and _text(around).contains("angle 3 of 3"), "capture_editor_viewport angles: 3 vistas de la verde · %s" % [_center_colors(around)])
	_expect(editor_camera.global_transform.is_equal_approx(before), "la vista del editor no se movió")
	var wrong: Dictionary = await _call("capture_editor_viewport", {"which": "3d", "camera": "Nope"})
	_expect(wrong.get("isError", false) and _text(wrong).contains("not a Camera3D"), "capture_editor_viewport camera inexistente → error")
	var flat: Dictionary = await _call("capture_editor_viewport", {"which": "2d", "angles": 2})
	_expect(flat.get("isError", false) and _text(flat).contains("3D scenes"), "capture_editor_viewport angles en 2d → error")
	EditorInterface.open_scene_from_path(FIXTURE_SCENE)
	for _frame in 3:
		await _tree.process_frame


## La receta Blender → Godot de la wiki (m11-88), de punta a punta y sin Blender: el .glb que
## exportaría Blender (una caja de 1 m con su material, la base en el piso) entra con import_model, se
## mira con preview_model y se ubica con instantiate_scene en una escena 3D. Los .glb rotos de
## tests/fixtures/models/invalid no se copian. Las dos carpetas tienen .gdignore: el editor no las
## importa, como una carpeta temporal de afuera (desde afuera, import_model pide permiso y acá nadie
## contesta la tarjeta).
func _check_model_recipe() -> void:
	var target_dir := "res://tests/tmp/recipe"
	var level := target_dir.path_join("level.tscn")
	for file: String in ["crate.glb", "crate.glb.import", "level.tscn"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(target_dir.path_join(file)))
	var imported := await _call_text("run", {"method": "import_model", "params": {"from": "res://tests/fixtures/models/blender_export/crate.glb", "to": target_dir}})
	_expect(imported.begins_with("Imported %s/crate.glb" % target_dir) and imported.contains("1 meshes, 1 materials"), "receta: import_model · " + imported)
	_expect(imported.contains("size (1.000, 1.000, 1.000)") and imported.contains("preview_model"), "receta: la caja mide 1 m y sugiere preview_model · " + imported)
	var model := target_dir.path_join("crate.glb")
	var preview: Dictionary = await _call("run", {"method": "preview_model", "params": {"path": model}})
	var images: Array = preview.get("content", []).filter(func(block: Dictionary) -> bool: return block.get("type") == "image")
	_expect(images.size() == 4 and _text(preview).contains("angle 4 of 4"), "receta: preview_model, 4 vistas · " + _text(preview).left(200))
	if not images.is_empty():
		# Las caras iluminadas distinto, todas del color de la madera (rojo > verde > azul).
		var image := Image.new()
		image.load_png_from_buffer(Marshalls.base64_to_raw(str(images[0].data)))
		var background: Color = image.get_pixel(0, 0)
		var shades := {}
		for y in range(0, image.get_height(), 6):
			for x in range(0, image.get_width(), 6):
				var color := image.get_pixel(x, y)
				if not color.is_equal_approx(background) and color.r > color.g and color.g > color.b:
					shades[Color(snappedf(color.r, 0.05), snappedf(color.g, 0.05), snappedf(color.b, 0.05))] = true
		_expect(shades.size() >= 2, "receta: preview_model muestra la caja con su material y caras con distinta luz (%d tonos)" % shades.size())
	var created := await _call_text("create_scene", {"path": level, "root_type": "Node3D", "root_name": "Level"})
	_expect(created.contains("Created"), "receta: escena 3D · " + created)
	EditorInterface.open_scene_from_path(level)
	for _frame in 3:
		await _tree.process_frame
	var placed := await _call_text("instantiate_scene", {"parent": ".", "scene_path": model, "name": "Crate", "position": [2, 0, -3], "rotation_degrees": [0, 45, 0], "scale": [1.5]})
	var root := EditorInterface.get_edited_scene_root()
	var crate := root.get_node_or_null("Crate") as Node3D if root else null
	_expect(crate != null and crate.scene_file_path == model and crate.owner == root and crate.position == Vector3(2, 0, -3)
		and crate.rotation_degrees.is_equal_approx(Vector3(0, 45, 0)) and crate.scale == Vector3(1.5, 1.5, 1.5), "receta: instantiate_scene la ubica · " + placed)
	EditorInterface.save_scene()
	EditorInterface.close_scene()
	for broken: Array in [["not_a_model.glb", "Not a GLB 2.0 file"], ["truncated.glb", "Not a GLB 2.0 file"], ["cycle.glb", "cycle"],
			["external_file.glb", "names the file"], ["required_extension.glb", "requires the glTF extensions"]]:
		var refused: Dictionary = await _call("run", {"method": "import_model", "params": {"from": "res://tests/fixtures/models/invalid/" + broken[0], "to": target_dir}})
		_expect(refused.get("isError", false) and _text(refused).contains(broken[1]), "receta: import_model rechaza %s · %s" % [broken[0], _text(refused)])
		_expect(not FileAccess.file_exists(target_dir.path_join(broken[0])), "receta: %s no se copia" % broken[0])
	EditorInterface.open_scene_from_path(FIXTURE_SCENE)
	for _frame in 3:
		await _tree.process_frame


## El color del centro de cada imagen de un resultado: "red", "green" u "other".
func _center_colors(result: Dictionary) -> Array:
	var colors: Array = []
	for block: Dictionary in result.get("content", []):
		if block.get("type") != "image":
			continue
		var image := Image.new()
		if image.load_png_from_buffer(Marshalls.base64_to_raw(block.data)) != OK:
			colors.append("corrupt")
			continue
		var pixel := image.get_pixel(image.get_width() / 2, image.get_height() / 2)
		colors.append("red" if pixel.r > 0.9 and pixel.g < 0.1 and pixel.b < 0.1 else ("green" if pixel.g > 0.9 and pixel.r < 0.1 and pixel.b < 0.1 else "other %s" % pixel))
	return colors
