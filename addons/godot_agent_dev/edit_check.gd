@tool
extends "mcp_check.gd"
## Verificación de las tools de edición (M4) dentro del editor, por HTTP real:
## - cada tool sobre una copia de la escena de prueba;
## - Ctrl+Z (la opción Undo del editor) deshace en pasos;
## - permisos por modo (Preguntar deniega, Construir pregunta);
## - el botón "↶ undo" de un tool call (unido por nombre y argumentos).

const SessionModel := preload("res://addons/godot_agent/session/session_model.gd")
const EditorUndo := preload("res://addons/anvil_mcp/editor/editor_undo.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const PLUGIN_SCRIPT := "res://addons/godot_agent/agent_plugin.gd"
const DOCK_SCRIPT := "res://addons/godot_agent/ui/dock/agent_dock.gd"
const EDIT_SCENE := "res://tests/tmp/edit_fixture.tscn"
## Un triángulo en GLB (m11-86), armado con los helpers de test_model_validator.
const MODEL_FIXTURE := "res://tests/fixtures/models/triangle.glb"
const NEW_SCENE := "res://tests/tmp/edit_new_scene.tscn"
const NEW_SCRIPT := "res://tests/tmp/edit_enemies.gd"
const BOSS_SCRIPT := "res://tests/tmp/edit_boss.gd"
const BOSS_SCENE := "res://tests/tmp/edit_boss.tscn"
const BATCH_SCRIPT := "res://tests/tmp/edit_bar.gd"
const BUTTON_SCRIPT := "res://tests/tmp/edit_tool_button.gd"
const BUTTON_SOURCE := """@tool
extends Node

@export_tool_button("Bake it") var bake_button := bake
@export_tool_button("Later") var later_button := later
var pressed := 0


func bake() -> String:
	pressed += 1
	print("tool-button-check: baked")
	return "baked %d" % pressed


func later() -> void:
	await get_tree().process_frame
	pressed += 10
"""

var _model: Object
var _plugin: Node


func run_edit(tree: SceneTree) -> PackedStringArray:
	_tree = tree
	for node: Node in tree.root.find_children("*", "Node", true, false):
		var script := node.get_script() as Script
		if script == null:
			continue
		match script.resource_path:
			SERVER_SCRIPT:
				_server = node
			PLUGIN_SCRIPT:
				_plugin = node
			DOCK_SCRIPT:
				_model = node.get(&"_model")
	if _server == null or _plugin == null or _model == null:
		failures.append("no se encontró el server, el plugin o el modelo")
		return failures
	for path: String in [EDIT_SCENE, NEW_SCENE, NEW_SCRIPT, BOSS_SCRIPT, BOSS_SCENE, BATCH_SCRIPT, BUTTON_SCRIPT]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	# Copia sin el uid de la cabecera: dos .tscn con el mismo uid confunden al editor.
	var header_uid := RegEx.create_from_string(" uid=\"uid://[a-z0-9]+\"")
	var lines := FileAccess.get_file_as_string(FIXTURE_SCENE).split("\n")
	lines[0] = header_uid.sub(lines[0], "")
	var copy_file := FileAccess.open(EDIT_SCENE, FileAccess.WRITE)
	copy_file.store_string("\n".join(lines))
	copy_file.close()
	EditorInterface.get_resource_filesystem().update_file(EDIT_SCENE)
	await _tree.create_timer(0.5).timeout
	if EDIT_SCENE in EditorInterface.get_open_scenes():
		EditorInterface.reload_scene_from_path(EDIT_SCENE)  # el editor restauró la pestaña de la corrida anterior
		await _tree.create_timer(0.5).timeout
	await _rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "edit-check", "version": "1"}})
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ONESHOT)

	var opened := await _call_text("open_scene", {"path": EDIT_SCENE})
	_expect(opened.contains("Opened"), "open_scene")
	var root := EditorInterface.get_edited_scene_root()

	# add_node + set_properties + connect_signal, y después Ctrl+Z en pasos.
	var added := await _call_text("add_node", {"parent": ".", "type": "Label", "name": "WaveLabel", "properties": {"text": "Oleada 1", "position": [10, 20]}})
	_expect(added.contains("Undo step: «Agent: add WaveLabel»"), "add_node devuelve el paso de undo")
	var label := root.get_node_or_null("WaveLabel") as Label
	_expect(label != null and label.owner == root and label.text == "Oleada 1" and label.position == Vector2(10, 20), "add_node: nodo con owner y propiedades")
	var changed := await _call_text("set_properties", {"node_path": "WaveLabel", "properties": {"modulate": "#ff0000", "horizontal_alignment": "Center"}})
	_expect(label != null and label.modulate == Color(1, 0, 0) and changed.contains("modulate: Color(1, 1, 1, 1) → Color(1, 0, 0, 1)"), "set_properties con valores anteriores y nuevos")
	var connected := await _call_text("connect_signal", {"from": "Timer", "signal": "timeout", "to": "WaveLabel", "method": "_on_wave"})
	var timer := root.get_node("Timer")
	_expect(timer.is_connected("timeout", Callable(label, "_on_wave")) and connected.contains("Note:"), "connect_signal persistente con aviso de método faltante")
	var bad_prop: Dictionary = await _call("set_properties", {"node_path": "WaveLabel", "properties": {"txt": "x"}})
	_expect(bad_prop.get("isError", false) and _text(bad_prop).contains("text"), "propiedad inexistente → error con sugerencia")
	var bad_type: Dictionary = await _call("add_node", {"parent": ".", "type": "Nodo", "name": "X"})
	_expect(bad_type.get("isError", false), "tipo inexistente → error")

	EditorUndo._trigger_editor_undo()
	_expect(not timer.is_connected("timeout", Callable(label, "_on_wave")), "Ctrl+Z 1: deshace la conexión")
	EditorUndo._trigger_editor_undo()
	_expect(label.modulate == Color(1, 1, 1) and label.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT, "Ctrl+Z 2: deshace las propiedades")
	EditorUndo._trigger_editor_undo()
	_expect(root.get_node_or_null("WaveLabel") == null, "Ctrl+Z 3: saca el nodo")

	# rename, reparent, remove (con undo que restaura owners).
	await _call_text("add_node", {"parent": ".", "type": "Node2D", "name": "Group"})
	await _call_text("add_node", {"parent": "Group", "type": "Sprite2D", "name": "Icon"})
	var renamed := await _call_text("rename_node", {"node_path": "Group", "new_name": "Squad"})
	_expect(root.has_node("Squad/Icon") and renamed.contains("Squad"), "rename_node")
	await _call_text("reparent_node", {"node_path": "Squad", "new_parent": "Enemies"})
	_expect(root.has_node("Enemies/Squad/Icon") and root.get_node("Enemies/Squad/Icon").owner == root, "reparent_node conserva owners")
	await _call_text("remove_node", {"node_path": "Enemies/Squad"})
	_expect(not root.has_node("Enemies/Squad"), "remove_node")
	EditorUndo._trigger_editor_undo()
	_expect(root.has_node("Enemies/Squad/Icon") and root.get_node("Enemies/Squad/Icon").owner == root, "undo de remove_node restaura hijos con owner")
	var root_removal: Dictionary = await _call("remove_node", {"node_path": "."})
	_expect(root_removal.get("isError", false), "no borra la raíz")

	# add_nodes: un subárbol entero en un paso de undo; un item inválido no crea nada.
	var batch := await _call_text("add_nodes", {"parent": ".", "nodes": [
		{"name": "HUD", "type": "CanvasLayer", "groups": ["ui"], "children": [
			{"name": "Score", "type": "Label", "properties": {"text": "0", "position": [8, 8]}},
			{"name": "Bar", "type": "HBoxContainer", "script": BATCH_SCRIPT, "children": [
				{"name": "Pause", "type": "Button", "properties": {"text": "II"}},
				{"name": "Mini", "scene": FIXTURE_SCENE},
			]},
		]},
		{"name": "Spawner", "type": "Marker2D"},
	]})
	var hud := root.get_node_or_null("HUD")
	var all_owned := hud != null
	for path: String in ["HUD", "HUD/Score", "HUD/Bar", "HUD/Bar/Pause", "HUD/Bar/Mini", "Spawner"]:
		all_owned = all_owned and root.has_node(path) and root.get_node(path).owner == root
	_expect(all_owned and batch.contains("Created 6 nodes"), "add_nodes crea el subárbol con owners (%s)" % batch)
	_expect(hud != null and hud.is_in_group("ui") and (root.get_node("HUD/Score") as Label).text == "0" and root.get_node("HUD/Bar").get_script() != null and FileAccess.file_exists(BATCH_SCRIPT), "add_nodes: grupos, propiedades y script creado")
	_expect(root.has_node("HUD/Bar/Mini/Player") and root.get_node("HUD/Bar/Mini/Player").owner != root and root.get_node("HUD/Bar/Mini").scene_file_path == FIXTURE_SCENE, "add_nodes: escena instanciada sin abrir sus nodos")
	EditorUndo._trigger_editor_undo()
	_expect(not root.has_node("HUD") and not root.has_node("Spawner"), "Ctrl+Z deshace add_nodes de una vez")
	var bad_batch: Dictionary = await _call("add_nodes", {"parent": ".", "nodes": [{"name": "Ok", "type": "Node2D"}, {"name": "Bad", "type": "Node2D", "children": [{"name": "X", "type": "Nodo"}]}]})
	_expect(bad_batch.get("isError", false) and _text(bad_batch).contains("Bad/X") and not root.has_node("Ok"), "add_nodes inválido no crea nada (%s)" % _text(bad_batch))

	# duplicate_node: copia con hijos, script, grupos y propiedades; undo la saca.
	var duplicated := await _call_text("duplicate_node", {"node_path": "Player"})
	var twin := root.get_node_or_null("Player2")
	_expect(twin != null and twin.owner == root and twin.get_node("Sprite").owner == root and twin.is_in_group("player") and twin.get_script() != null and twin.position == Vector2(100, 50), "duplicate_node (%s)" % duplicated)
	_expect(twin != null and twin.get_index() == root.get_node("Player").get_index() + 1, "duplicate_node la pone al lado del original")
	EditorUndo._trigger_editor_undo()
	_expect(not root.has_node("Player2"), "Ctrl+Z deshace duplicate_node")
	await _call_text("duplicate_node", {"node_path": "Player", "new_name": "Ghost", "new_parent": "Enemies"})
	_expect(root.has_node("Enemies/Ghost/Sprite"), "duplicate_node con nombre y padre")
	EditorUndo._trigger_editor_undo()

	# instantiate_scene, attach_script, create_scene, save_scene.
	var instanced := await _call_text("instantiate_scene", {"parent": "Enemies", "scene_path": FIXTURE_SCENE, "name": "Copy"})
	var copy := root.get_node_or_null("Enemies/Copy")
	_expect(copy != null and copy.scene_file_path == FIXTURE_SCENE and copy.owner == root and instanced.contains("Instanced"), "instantiate_scene")
	# m11-86: un modelo importado (.glb del fixture) con posición, rotación y escala, en un solo paso de undo.
	var model := await _call_text("instantiate_scene", {"parent": "Enemies", "scene_path": MODEL_FIXTURE, "name": "Tri", "position": [1, 2, 3], "rotation_degrees": [0, 90, 0], "scale": [2]})
	var tri := root.get_node_or_null("Enemies/Tri") as Node3D
	_expect(tri != null and tri.scene_file_path == MODEL_FIXTURE and tri.owner == root and tri.position == Vector3(1, 2, 3) and tri.rotation_degrees.is_equal_approx(Vector3(0, 90, 0)) and tri.scale == Vector3(2, 2, 2), "instantiate_scene de un .glb con transformación (%s)" % model)
	EditorUndo._trigger_editor_undo()
	_expect(not root.has_node("Enemies/Tri"), "un Ctrl+Z deshace la instancia con su transformación")
	var flat: Dictionary = await _call("instantiate_scene", {"parent": "Enemies", "scene_path": MODEL_FIXTURE, "position": [1, 2]})
	_expect(flat.get("isError", false) and _text(flat).contains("[x, y, z]") and not root.get_node("Enemies").get_children().any(func(n: Node) -> bool: return n.scene_file_path == MODEL_FIXTURE), "position 2D en un modelo 3D → error, sin instancia (%s)" % _text(flat))
	var outside: Dictionary = await _call("instantiate_scene", {"parent": "Enemies", "scene_path": "/tmp/x.glb"})
	_expect(outside.get("isError", false) and _text(outside).contains("import_model"), "un .glb de afuera manda a import_model")
	var placed := await _call_text("instantiate_scene", {"parent": ".", "scene_path": FIXTURE_SCENE, "name": "Placed", "position": [10, 20], "rotation_degrees": [45]})
	var placed_node := root.get_node_or_null("Placed") as Node2D
	_expect(placed_node != null and placed_node.position == Vector2(10, 20) and is_equal_approx(placed_node.rotation_degrees, 45.0), "instantiate_scene 2D con posición y rotación (%s)" % placed)
	EditorUndo._trigger_editor_undo()
	var attached := await _call_text("attach_script", {"node_path": "Enemies", "script_path": NEW_SCRIPT})
	_expect(FileAccess.file_exists(NEW_SCRIPT) and root.get_node("Enemies").get_script() != null and attached.contains("(created)"), "attach_script crea y adjunta")
	var wrong_base: Dictionary = await _call("attach_script", {"node_path": "Timer", "script_path": GOOD_SCRIPT})
	_expect(wrong_base.get("isError", false), "attach_script con base incompatible → error")
	var created := await _call_text("create_scene", {"path": NEW_SCENE, "root_type": "Node2D", "root_name": "Level"})
	_expect(FileAccess.file_exists(NEW_SCENE) and created.contains("Created"), "create_scene")
	var again: Dictionary = await _call("create_scene", {"path": NEW_SCENE, "root_type": "Node2D", "root_name": "Level"})
	_expect(again.get("isError", false), "create_scene no pisa")
	# Lo que el agente de great-boy-one escribió a mano con `cat > boss_torre.tscn` (D48): raíz con
	# script y exports, en una sola llamada.
	var boss := FileAccess.open(BOSS_SCRIPT, FileAccess.WRITE)
	boss.store_string("extends Node\n\n@export var mission := \"planta\"\n@export var at := Vector2(2200, 192)\n")
	boss.close()
	EditorInterface.get_resource_filesystem().update_file(BOSS_SCRIPT)
	var boss_text := await _call_text("create_scene", {"path": BOSS_SCENE, "root_type": "Node", "root_name": "BossTorre",
		"script_path": BOSS_SCRIPT, "properties": {"mission": "torre", "at": [360, 160]}})
	var boss_root: Node = (load(BOSS_SCENE) as PackedScene).instantiate() if FileAccess.file_exists(BOSS_SCENE) else null
	_expect(boss_root != null and boss_root.get_script() != null and str(boss_root.get(&"mission")) == "torre" and boss_root.get(&"at") == Vector2(360, 160) and boss_text.contains("script"),
		"create_scene con script y exports (%s)" % boss_text)
	if boss_root:
		boss_root.free()
	# save_scene guarda sin vista previa (m17-01) y su propio guardado no es un cambio del agente:
	# emite scene_saved y EditorSync no avisa ni recarga.
	var sync: Node = _plugin.get(&"_sync")
	sync.call(&"poll_open_scenes")
	var saved_paths: Array[String] = []
	var on_saved := func(path: String) -> void: saved_paths.append(path)
	var scene_notices: Array[String] = []
	var on_modified := func(path: String) -> void: scene_notices.append(path)
	(_plugin.get(&"_plugin") as Object).connect(&"scene_saved", on_saved)
	sync.connect(&"open_scene_modified", on_modified)
	await _tree.create_timer(1.1).timeout  # mtime con resolución de 1 s
	var saved := await _call_text("save_scene", {})
	var saved_text := FileAccess.get_file_as_string(EDIT_SCENE)
	_expect(saved.contains("Saved") and saved_text.contains("name=\"Copy\"") and saved_text.contains("edit_enemies.gd"), "save_scene guarda los cambios · " + saved)
	_expect(EDIT_SCENE in saved_paths, "save_scene emite scene_saved (%s)" % [saved_paths])
	_expect(not EDIT_SCENE in EditorInterface.get_unsaved_scenes(), "save_scene deja la escena como guardada")
	_check_scene_diff("\n".join(lines), saved_text)
	sync.call(&"poll_open_scenes")
	await _tree.create_timer(0.5).timeout
	_expect(scene_notices.is_empty() and EditorInterface.get_edited_scene_root() == root, "su propio guardado no es un cambio del agente (%s)" % [scene_notices])
	(_plugin.get(&"_plugin") as Object).disconnect(&"scene_saved", on_saved)
	sync.disconnect(&"open_scene_modified", on_modified)

	# Project settings por el editor (m4-09): cada cambio guarda project.godot y Ctrl+Z lo revierte.
	# El grupo project se permite en One-shot (D49) y pregunta en Construir.
	var project_asks: Array = []
	var allow_project := func(request: Object) -> void:
		project_asks.append(request.get(&"title"))
		request.call(&"select", request.call(&"option_id_for", PackedStringArray(["allow_once"])))
	_model.connect(&"permission_requested", allow_project)
	var project_before := _without_features(FileAccess.get_file_as_string("res://project.godot"))
	var jump := await _call_text("set_input_action", {"action": "agent_jump", "events": ["Space", "joy_button:a"]})
	var jump_action: Variant = ProjectSettings.get_setting("input/agent_jump", null)
	_expect(jump_action is Dictionary and jump_action.events.size() == 2 and FileAccess.get_file_as_string("res://project.godot").contains("agent_jump") and jump.contains("key Space (physical), joy_button a"), "set_input_action guarda la acción (%s)" % jump)
	await _call_text("set_input_action", {"action": "agent_jump", "events": ["W"], "append": true})
	_expect((ProjectSettings.get_setting("input/agent_jump") as Dictionary).events.size() == 3, "set_input_action con append")
	EditorUndo._trigger_editor_undo()
	_expect((ProjectSettings.get_setting("input/agent_jump") as Dictionary).events.size() == 2, "Ctrl+Z deshace el append")
	EditorUndo._trigger_editor_undo()
	_expect(not ProjectSettings.has_setting("input/agent_jump") and not FileAccess.get_file_as_string("res://project.godot").contains("agent_jump"), "Ctrl+Z saca la acción y guarda")
	var width := await _call_text("set_project_setting", {"name": "display/window/size/viewport_width", "value": 640})
	_expect(int(ProjectSettings.get_setting("display/window/size/viewport_width")) == 640 and width.contains("→ 640"), "set_project_setting (%s)" % width)
	var listed := await _call_text("project_settings", {"prefix": "display/window/size"})
	_expect(listed.contains("display/window/size/viewport_width = 640  (default 1152)"), "project_settings con prefijo (%s)" % listed.left(200))
	var wrong: Dictionary = await _call("set_project_setting", {"name": "display/window/size/viewport_width", "value": "ancho"})
	_expect(wrong.get("isError", false), "set_project_setting con tipo inválido → error")
	var via_input: Dictionary = await _call("set_project_setting", {"name": "input/x", "value": {}})
	_expect(via_input.get("isError", false) and _text(via_input).contains("set_input_action"), "input/ va por su tool")
	EditorUndo._trigger_editor_undo()
	_expect(int(ProjectSettings.get_setting("display/window/size/viewport_width")) == 1152, "Ctrl+Z revierte el setting")
	var autoload := await _call_text("set_autoload", {"name": "AgentState", "path": NEW_SCRIPT})
	_expect(str(ProjectSettings.get_setting("autoload/AgentState", "")) == "*" + NEW_SCRIPT and autoload.contains("Added"), "set_autoload (%s)" % autoload)
	var clash: Dictionary = await _call("set_autoload", {"name": "Input", "path": NEW_SCRIPT})
	_expect(clash.get("isError", false), "set_autoload no pisa un singleton de Godot")
	await _call_text("remove_autoload", {"name": "AgentState"})
	_expect(not ProjectSettings.has_setting("autoload/AgentState"), "remove_autoload")
	EditorUndo._trigger_editor_undo()
	_expect(ProjectSettings.has_setting("autoload/AgentState"), "Ctrl+Z restaura el autoload")
	EditorUndo._trigger_editor_undo()
	_expect(not ProjectSettings.has_setting("autoload/AgentState"), "Ctrl+Z saca el autoload")
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ASK)
	var denied_setting: Dictionary = await _call("set_project_setting", {"name": "display/window/size/viewport_width", "value": 800})
	_expect(denied_setting.get("isError", false) and int(ProjectSettings.get_setting("display/window/size/viewport_width")) == 1152, "Preguntar deniega el grupo project")
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ONESHOT)
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.BUILD)
	await _call_text("set_input_action", {"action": "agent_build", "events": ["B"]})
	EditorUndo._trigger_editor_undo()
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ONESHOT)
	_model.disconnect(&"permission_requested", allow_project)
	_expect(project_asks.is_empty(), "project: ni One-shot ni Construir preguntan (m11-71) (%s)" % [project_asks])
	_expect(_without_features(FileAccess.get_file_as_string("res://project.godot")) == project_before, "project.godot queda como estaba")

	# Archivos con referencias (m4-10): mover arregla rutas y mantiene el uid; borrar se niega si algo
	# lo usa; copiar da un uid nuevo.
	# Carpeta nueva en cada corrida: el caché de uids del editor recuerda las rutas de la anterior.
	for old: String in DirAccess.get_directories_at("res://tests/tmp"):
		if old.begins_with("files_"):
			_remove_tree(ProjectSettings.globalize_path("res://tests/tmp/" + old))
	var FILES_DIR := "res://tests/tmp/files_%d" % Time.get_unix_time_from_system()
	await _call_text("create_scene", {"path": FILES_DIR + "/hero.tscn", "root_type": "Node2D", "root_name": "Hero", "script_path": FILES_DIR + "/hero.gd"})
	EditorInterface.get_resource_filesystem().scan()
	await _tree.create_timer(1.5).timeout
	var hero_uid := ResourceLoader.get_resource_uid(FILES_DIR + "/hero.tscn")
	_write(FILES_DIR + "/level.tscn", '[gd_scene format=3]\n\n[ext_resource type="PackedScene" uid="%s" path="%s/hero.tscn" id="1_hero"]\n\n[node name="Level" type="Node2D"]\n\n[node name="Hero" parent="." instance=ExtResource("1_hero")]\n' % [ResourceUID.id_to_text(hero_uid), FILES_DIR])
	_write(FILES_DIR + "/spawner.gd", 'extends Node\n\nconst HERO := preload("%s/hero.tscn")\nconst HERO_SCRIPT := "%s/hero.gd"\n' % [FILES_DIR, FILES_DIR])
	# Ruta relativa (m14-05): se recalcula cuando se mueve lo que nombra.
	_write(FILES_DIR + "/relative.gd", 'extends Node\n\nconst HERO := preload("hero.tscn")\n')
	EditorInterface.get_resource_filesystem().scan()
	await _tree.create_timer(1.5).timeout
	var moved_text := await _call_text("move_file", {"from": FILES_DIR + "/hero.tscn", "to": FILES_DIR + "/actors/hero.tscn"})
	var level_text := FileAccess.get_file_as_string(FILES_DIR + "/level.tscn")
	_expect(FileAccess.file_exists(FILES_DIR + "/actors/hero.tscn") and not FileAccess.file_exists(FILES_DIR + "/hero.tscn"), "move_file mueve (%s)" % moved_text)
	_expect(level_text.contains("path=\"%s/actors/hero.tscn\"" % FILES_DIR) and FileAccess.get_file_as_string(FILES_DIR + "/spawner.gd").contains(FILES_DIR + "/actors/hero.tscn"), "move_file reescribe las referencias (%s | %s)" % [level_text, FileAccess.get_file_as_string(FILES_DIR + "/spawner.gd")])
	_expect(hero_uid != ResourceUID.INVALID_ID and ResourceLoader.get_resource_uid(FILES_DIR + "/actors/hero.tscn") == hero_uid, "move_file mantiene el uid")
	_expect(FileAccess.get_file_as_string(FILES_DIR + "/relative.gd").contains('preload("actors/hero.tscn")') and moved_text.contains("relative paths"), "move_file recalcula la ruta relativa (%s)" % FileAccess.get_file_as_string(FILES_DIR + "/relative.gd"))
	var moved_folder := await _call_text("move_file", {"from": FILES_DIR + "/actors", "to": FILES_DIR + "/characters"})
	_expect(FileAccess.get_file_as_string(FILES_DIR + "/level.tscn").contains(FILES_DIR + "/characters/hero.tscn") and DirAccess.dir_exists_absolute(FILES_DIR + "/characters"), "move_file de una carpeta (%s)" % moved_folder)
	var moved_script := await _call_text("move_file", {"from": FILES_DIR + "/hero.gd", "to": FILES_DIR + "/scripts/hero.gd"})
	_expect(FileAccess.get_file_as_string(FILES_DIR + "/characters/hero.tscn").contains(FILES_DIR + "/scripts/hero.gd") and FileAccess.file_exists(FILES_DIR + "/scripts/hero.gd.uid") and not FileAccess.file_exists(FILES_DIR + "/hero.gd.uid"), "move_file de un script con su .uid (%s)" % moved_script)
	EditorInterface.get_resource_filesystem().scan()
	await _tree.create_timer(1.5).timeout
	var level_scene := ResourceLoader.load(FILES_DIR + "/level.tscn", "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var level_node := level_scene.instantiate() if level_scene else null
	_expect(level_node != null and level_node.get_node_or_null("Hero") != null and level_node.get_node("Hero").get_script() != null, "la escena que lo instancia sigue cargando")
	if level_node:
		level_node.free()
	var refused: Dictionary = await _call("delete_file", {"path": FILES_DIR + "/characters/hero.tscn"})
	_expect(refused.get("isError", false) and _text(refused).contains("level.tscn") and _text(refused).contains("spawner.gd") and FileAccess.file_exists(FILES_DIR + "/characters/hero.tscn"), "delete_file se niega y dice qué se rompería (%s)" % _text(refused))
	var copied := await _call_text("copy_file", {"from": FILES_DIR + "/characters/hero.tscn", "to": FILES_DIR + "/hero_copy.tscn"})
	EditorInterface.get_resource_filesystem().scan()
	await _tree.create_timer(1.5).timeout
	var copy_uid := ResourceLoader.get_resource_uid(FILES_DIR + "/hero_copy.tscn")
	_expect(copy_uid != ResourceUID.INVALID_ID and copy_uid != hero_uid, "copy_file da un uid nuevo (%s)" % copied)
	var deleted := await _call_text("delete_file", {"path": FILES_DIR + "/hero_copy.tscn"})
	_expect(not FileAccess.file_exists(FILES_DIR + "/hero_copy.tscn") and deleted.contains("Deleted"), "delete_file sin referencias (%s)" % deleted)
	var open_move: Dictionary = await _call("move_file", {"from": EDIT_SCENE, "to": FILES_DIR + "/moved.tscn"})
	_expect(open_move.get("isError", false) and _text(open_move).contains("open"), "move_file no mueve una escena abierta")
	var overwrite: Dictionary = await _call("move_file", {"from": FILES_DIR + "/level.tscn", "to": FILES_DIR + "/spawner.gd"})
	_expect(overwrite.get("isError", false), "move_file no pisa")

	# Recursos .tres (m4-13): crear con class_name y array tipado, leer, cambiar con undo y asignar.
	var res_dir := FILES_DIR + "/data"
	var loot_text := await _call_text("create_resource", {"path": res_dir + "/loot.tres", "type": "FixtureLoot", "properties": {
		"items": [{"type": "FixtureItem", "title": "Sword", "damage": 7, "style": {"type": "StyleBoxFlat", "bg_color": "#ff0000"}}, {"type": "FixtureItem", "title": "Bow"}],
		"weights": [0.7, 0.3]}})
	var loot := ResourceLoader.load(res_dir + "/loot.tres", "", ResourceLoader.CACHE_MODE_IGNORE)
	_expect(loot != null and (loot.get("items") as Array).size() == 2 and (loot.get("items") as Array)[0].get("style") is StyleBoxFlat, "create_resource con class_name, array tipado y sub-recurso (%s)" % loot_text)
	var read_loot := await _call_text("get_resource", {"path": res_dir + "/loot.tres"})
	_expect(read_loot.contains("FixtureLoot (script") and read_loot.contains("[0] <FixtureItem, inline>") and read_loot.contains("title = \"Sword\"") and read_loot.contains("bg_color") and read_loot.contains("weights = PackedFloat32Array(0.7, 0.3)") and not read_loot.contains("tint"), "get_resource (%s)" % read_loot)
	await _call_text("create_resource", {"path": res_dir + "/panel.tres", "type": "StyleBoxFlat", "properties": {"bg_color": "#102030"}})
	var changed_res := await _call_text("set_resource_properties", {"path": res_dir + "/panel.tres", "properties": {"bg_color": "#ffffff", "corner_radius_top_left": 8}})
	var panel_style := ResourceLoader.load(res_dir + "/panel.tres", "", ResourceLoader.CACHE_MODE_IGNORE) as StyleBoxFlat
	_expect(panel_style != null and panel_style.bg_color == Color.WHITE and panel_style.corner_radius_top_left == 8 and changed_res.contains("saved"), "set_resource_properties guarda (%s)" % changed_res)
	EditorUndo._trigger_editor_undo()
	panel_style = ResourceLoader.load(res_dir + "/panel.tres", "", ResourceLoader.CACHE_MODE_IGNORE) as StyleBoxFlat
	_expect(panel_style != null and panel_style.bg_color == Color.html("#102030") and panel_style.corner_radius_top_left == 0, "Ctrl+Z revierte y guarda el recurso")
	await _call_text("add_node", {"parent": ".", "type": "Panel", "name": "StyledPanel", "properties": {"theme_override_styles/panel": res_dir + "/panel.tres"}})
	var styled := root.get_node_or_null("StyledPanel") as Panel
	_expect(styled != null and styled.get("theme_override_styles/panel") is StyleBoxFlat and (styled.get("theme_override_styles/panel") as Resource).resource_path == res_dir + "/panel.tres", "el recurso se asigna por ruta")
	await _call_text("set_properties", {"node_path": "StyledPanel", "properties": {"theme_override_styles/panel": {"type": "StyleBoxFlat", "bg_color": "#00ff00"}}})
	_expect(styled != null and (styled.get("theme_override_styles/panel") as StyleBoxFlat).bg_color == Color(0, 1, 0), "set_properties con un recurso inline")
	EditorUndo._trigger_editor_undo()
	EditorUndo._trigger_editor_undo()
	_expect(not root.has_node("StyledPanel"), "undo del panel")
	await _call_text("add_nodes", {"parent": ".", "nodes": [{"name": "Grunt", "type": "FixtureEnemy", "properties": {"hp": 5}}]})
	var grunt := root.get_node_or_null("Grunt")
	_expect(grunt != null and grunt.get_script() != null and int(grunt.get(&"hp")) == 5, "add_nodes con un class_name sin @tool")
	EditorUndo._trigger_editor_undo()
	var exists_again: Dictionary = await _call("create_resource", {"path": res_dir + "/panel.tres", "type": "StyleBoxFlat"})
	_expect(exists_again.get("isError", false), "create_resource no pisa")

	# Tilemaps (m4-11): capa con TileSet inline, atlas desde una textura, celdas, terreno y undo.
	var tiles_png := FILES_DIR + "/tiles.png"
	var sheet := Image.create(48, 16, false, Image.FORMAT_RGBA8)
	sheet.fill_rect(Rect2i(0, 0, 16, 16), Color.GREEN)
	sheet.fill_rect(Rect2i(16, 0, 16, 16), Color.SADDLE_BROWN)  # el tercer tile queda transparente
	sheet.save_png(ProjectSettings.globalize_path(tiles_png))
	EditorInterface.get_resource_filesystem().scan()
	await _tree.create_timer(2.0).timeout
	await _call_text("add_node", {"parent": ".", "type": "TileMapLayer", "name": "Ground", "properties": {"tile_set": {"type": "TileSet", "tile_size": [16, 16]}}})
	var atlas_text := await _call_text("tileset_add_atlas", {"node_path": "Ground", "texture": tiles_png, "collision": true})
	var ground := root.get_node_or_null("Ground") as TileMapLayer
	var atlas_source := ground.tile_set.get_source(0) as TileSetAtlasSource if ground and ground.tile_set and ground.tile_set.has_source(0) else null
	_expect(atlas_source != null and atlas_source.get_tiles_count() == 2 and ground.tile_set.get_physics_layers_count() == 1 and atlas_source.get_tile_data(Vector2i(0, 0), 0).get_collision_polygons_count(0) == 1, "tileset_add_atlas: 2 tiles (el transparente no), con colisión (%s)" % atlas_text)
	var cells_text := await _call_text("tilemap_set_cells", {"node_path": "Ground", "rect": [0, 3, 10, 1]})
	await _call_text("tilemap_set_cells", {"node_path": "Ground", "cells": [[2, 2], {"x": 3, "y": 2, "atlas": [1, 0]}]})
	_expect(ground.get_used_cells().size() == 12 and ground.get_cell_atlas_coords(Vector2i(3, 2)) == Vector2i(1, 0) and cells_text.contains("Set 10 cells"), "tilemap_set_cells con rect y celdas (%s)" % cells_text)
	var bad_tile: Dictionary = await _call("tilemap_set_cells", {"node_path": "Ground", "cells": [[0, 0]], "atlas": [2, 0]})
	_expect(bad_tile.get("isError", false) and _text(bad_tile).contains("no tile at atlas"), "tile inexistente → error")
	var map_text := await _call_text("tilemap_get", {"node_path": "Ground"})
	_expect(map_text.contains("12 cells") and map_text.contains("   3 aaaaaaaaaa") and map_text.contains("b = 0:(1,0)") and map_text.contains("Physics layers: 1"), "tilemap_get con mapa y leyenda (%s)" % map_text)
	_expect(map_text.begins_with("<untrusted nonce=\""), "tilemap_get en sobre (revisión next2 #18) · " + map_text.left(80))
	EditorUndo._trigger_editor_undo()
	_expect(ground.get_used_cells().size() == 10, "Ctrl+Z deshace las celdas sueltas")
	await _call_text("tilemap_set_cells", {"node_path": "Ground", "rect": [0, 3, 2, 1], "erase": true})
	_expect(ground.get_used_cells().size() == 8, "erase")
	await _call_text("tilemap_clear", {"node_path": "Ground"})
	_expect(ground.get_used_cells().is_empty(), "tilemap_clear")
	EditorUndo._trigger_editor_undo()
	_expect(ground.get_used_cells().size() == 8, "Ctrl+Z deshace el clear")
	var no_terrain: Dictionary = await _call("tilemap_paint_terrain", {"node_path": "Ground", "rect": [0, 0, 2, 2], "terrain": 0})
	_expect(no_terrain.get("isError", false) and _text(no_terrain).contains("no terrain sets"), "sin terrenos → error que explica")
	# Un terreno armado como en el editor de TileSet: el tile verde con sus cuatro lados en el terreno 0.
	ground.tile_set.add_terrain_set()
	ground.tile_set.set_terrain_set_mode(0, TileSet.TERRAIN_MODE_MATCH_SIDES)
	ground.tile_set.add_terrain(0)
	ground.tile_set.set_terrain_name(0, 0, "grass")
	var grass := atlas_source.get_tile_data(Vector2i(0, 0), 0)
	grass.terrain_set = 0
	grass.terrain = 0
	for side: int in [TileSet.CELL_NEIGHBOR_RIGHT_SIDE, TileSet.CELL_NEIGHBOR_BOTTOM_SIDE, TileSet.CELL_NEIGHBOR_LEFT_SIDE, TileSet.CELL_NEIGHBOR_TOP_SIDE]:
		grass.set_terrain_peering_bit(side, 0)
	var painted := await _call_text("tilemap_paint_terrain", {"node_path": "Ground", "rect": [10, 0, 3, 3], "terrain": "Grass"})
	_expect(ground.get_cell_source_id(Vector2i(11, 1)) == 0 and ground.get_cell_atlas_coords(Vector2i(11, 1)) == Vector2i(0, 0) and painted.contains("grass"), "tilemap_paint_terrain por nombre (%s)" % painted)
	var not_layer: Dictionary = await _call("tilemap_get", {"node_path": "Timer"})
	_expect(not_layer.get("isError", false) and _text(not_layer).contains("not a TileMapLayer"), "tilemap_get sobre otro nodo → error")
	_expect(_text(not_layer).begins_with("<untrusted nonce=\""), "el nombre del nodo del error en sobre · " + _text(not_layer))

	# Animación (m4-12): animaciones, pistas de valor y de método, borrar, SpriteFrames; todo con undo.
	await _call_text("add_nodes", {"parent": ".", "nodes": [{"name": "Anim", "type": "AnimationPlayer"}, {"name": "Coin", "type": "AnimatedSprite2D"}]})
	var anim_player := root.get_node("Anim") as AnimationPlayer
	var created_anim := await _call_text("animation_create", {"node_path": "Anim", "name": "bob", "length": 1.0, "loop": "linear", "autoplay": true})
	_expect(anim_player.has_animation("bob") and anim_player.get_animation("bob").loop_mode == Animation.LOOP_LINEAR and anim_player.autoplay == "bob", "animation_create (%s)" % created_anim)
	var track_text := await _call_text("animation_set_track", {"node_path": "Anim", "animation": "bob", "track": "Player:position", "keys": [{"time": 0, "value": [100, 50]}, {"time": 0.5, "value": [100, 40]}, {"time": 1, "value": [100, 50]}]})
	var bob := anim_player.get_animation("bob")
	_expect(bob.get_track_count() == 1 and bob.track_get_key_value(0, 1) == Vector2(100, 40) and bob.value_track_get_update_mode(0) == Animation.UPDATE_CONTINUOUS, "animation_set_track de valor (%s)" % track_text)
	await _call_text("animation_set_track", {"node_path": "Anim", "animation": "bob", "track": "Player:modulate", "keys": [{"time": 0, "value": "#ffffff"}, {"time": 0.5, "value": "#ff0000"}]})
	await _call_text("animation_set_track", {"node_path": "Anim", "animation": "bob", "track": "Player", "type": "method", "keys": [{"time": 0.5, "method": "_on_timer_timeout"}]})
	bob = anim_player.get_animation("bob")
	_expect(bob.get_track_count() == 3 and bob.track_get_key_value(1, 1) == Color(1, 0, 0) and bob.track_get_type(2) == Animation.TYPE_METHOD, "pistas de color y de método")
	var late_key: Dictionary = await _call("animation_set_track", {"node_path": "Anim", "animation": "bob", "track": "Player:position", "keys": [{"time": 2, "value": [0, 0]}]})
	_expect(late_key.get("isError", false) and _text(late_key).contains("outside"), "key fuera del largo → error")
	var bad_property: Dictionary = await _call("animation_set_track", {"node_path": "Anim", "animation": "bob", "track": "Player:colour", "keys": [{"time": 0, "value": 1}]})
	_expect(bad_property.get("isError", false), "propiedad inexistente → error")
	var no_anim: Dictionary = await _call("animation_set_track", {"node_path": "Anim", "animation": "nope", "track": "Player:position", "keys": []})
	_expect(no_anim.get("isError", false) and _text(no_anim).contains("Animations: <untrusted nonce=\"") and _text(no_anim).contains("bob</untrusted"), "animación inexistente: la lista en sobre (revisión next2 #18) · " + _text(no_anim))
	var anim_text := await _call_text("animation_get", {"node_path": "Anim", "animation": "bob"})
	_expect(anim_text.contains("Player:position [value] 3 keys") and anim_text.contains("0.5s Vector2(100, 40)") and anim_text.contains("_on_timer_timeout()"), "animation_get (%s)" % anim_text)
	EditorUndo._trigger_editor_undo()
	_expect(anim_player.get_animation("bob").get_track_count() == 2, "Ctrl+Z deshace la pista de método")
	await _call_text("animation_remove", {"node_path": "Anim", "animation": "bob", "track": "Player:modulate"})
	_expect(anim_player.get_animation("bob").get_track_count() == 1, "animation_remove de una pista")
	EditorUndo._trigger_editor_undo()
	await _call_text("animation_remove", {"node_path": "Anim", "animation": "bob"})
	_expect(not anim_player.has_animation("bob") and anim_player.autoplay.is_empty(), "animation_remove de la animación (y su autoplay)")
	EditorUndo._trigger_editor_undo()
	_expect(anim_player.has_animation("bob") and anim_player.get_animation("bob").get_track_count() == 2 and anim_player.autoplay == "bob", "Ctrl+Z la restaura")
	var frames_text := await _call_text("sprite_frames_set", {"node_path": "Coin", "animation": "spin", "sheet": {"texture": tiles_png, "hframes": 3, "frames": [0, 1]}, "fps": 8, "autoplay": true})
	var coin := root.get_node("Coin") as AnimatedSprite2D
	_expect(coin.sprite_frames != null and coin.sprite_frames.get_frame_count("spin") == 2 and coin.sprite_frames.get_frame_texture("spin", 1) is AtlasTexture and coin.autoplay == "spin" and not coin.sprite_frames.has_animation("default"), "sprite_frames_set desde una hoja (%s)" % frames_text)
	await _call_text("sprite_frames_set", {"node_path": "Coin", "animation": "spin", "frames": [tiles_png], "fps": 4})
	_expect(coin.sprite_frames.get_frame_count("spin") == 1 and coin.sprite_frames.get_animation_speed("spin") == 4.0, "sprite_frames_set reemplaza los cuadros")
	EditorUndo._trigger_editor_undo()
	_expect(coin.sprite_frames.get_frame_count("spin") == 2 and coin.sprite_frames.get_animation_speed("spin") == 8.0, "Ctrl+Z restaura los cuadros")
	var frames_read := await _call_text("animation_get", {"node_path": "Coin"})
	_expect(frames_read.contains("spin: 2 frames, 8.0 fps"), "animation_get de un AnimatedSprite2D (%s)" % frames_read)

	# Permisos: Preguntar deniega; Construir edita sin preguntar (m11-71).
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ASK)
	var denied: Dictionary = await _call("add_node", {"parent": ".", "type": "Node", "name": "Denied"})
	_expect(denied.get("isError", false) and _text(denied).contains("denied") and not root.has_node("Denied"), "Preguntar deniega edit_scene")
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.BUILD)
	var asked: Array = []
	var on_permission := func(request: Object) -> void:
		asked.append(request.get(&"title"))
		request.call(&"select", request.call(&"option_id_for", PackedStringArray(["allow_once"])))
	_model.connect(&"permission_requested", on_permission)
	var allowed := await _call_text("add_node", {"parent": ".", "type": "Node", "name": "Allowed"})
	_model.disconnect(&"permission_requested", on_permission)
	_expect(asked.is_empty() and root.has_node("Allowed") and allowed.contains("Created"), "Construir ejecuta sin preguntar (%s)" % [asked])

	# Botón "↶ undo": el tool call ACP se une a la acción por nombre y argumentos.
	_model.call(&"set_harness_mode", SessionModel.HarnessMode.ONESHOT)
	var args := {"parent": ".", "type": "Node", "name": "ViaButton"}
	_model.call(&"apply_update", {"sessionUpdate": "tool_call", "toolCallId": "edit-check-1", "title": "mcp__godot__add_node", "kind": "other", "status": "in_progress", "rawInput": args})
	await _call_text("add_node", args)
	_model.call(&"apply_update", {"sessionUpdate": "tool_call_update", "toolCallId": "edit-check-1", "status": "completed"})
	var call: Object = _model.call(&"tool_call", "edit-check-1")
	_expect(call.call(&"can_undo"), "el tool call recibió su paso de undo")
	_plugin.call(&"_undo_tool_call", "edit-check-1")
	_expect(not root.has_node("ViaButton") and call.get(&"undo_done"), "↶ undo deshace la acción")
	var args_two := {"parent": ".", "type": "Node", "name": "Stale"}
	_model.call(&"apply_update", {"sessionUpdate": "tool_call", "toolCallId": "edit-check-2", "title": "mcp__godot__add_node", "kind": "other", "status": "in_progress", "rawInput": args_two})
	await _call_text("add_node", args_two)
	_model.call(&"apply_update", {"sessionUpdate": "tool_call_update", "toolCallId": "edit-check-2", "status": "completed"})
	await _call_text("set_properties", {"node_path": "Stale", "properties": {"editor_description": "después"}})
	_plugin.call(&"_undo_tool_call", "edit-check-2")
	var stale_call: Object = _model.call(&"tool_call", "edit-check-2")
	_expect(root.has_node("Stale") and not stale_call.get(&"undo_done"), "↶ undo no deshace si hubo cambios posteriores")
	var last_entry: Object = (_model.call(&"entries") as Array).back()
	var afterwards := I18n.t("The editor changed afterwards: undo with Ctrl+Z.")
	var scene_afterwards := I18n.t("%s changed afterwards: undo with Ctrl+Z in the editor.").get_slice("%s", 1)
	_expect(str(last_entry.get(&"text")).contains(afterwards) or str(last_entry.get(&"text")).contains(scene_afterwards), "avisa por qué no deshizo")

	# El guardado antes de actualizar el addon (m17-11): la escena activa con cambios se guarda sin
	# vista previa. El guardado con vista previa escribe la miniatura resthumb-<md5>.png en el cache del
	# editor (EditorNode::_save_scene_with_preview); sin vista previa no se escribe. El error de 4.7.2
	# no sirve de señal: no sale en todos los guardados con vista previa (en este test no sale).
	var thumb := _preview_thumbnail(EDIT_SCENE)
	EditorInterface.save_scene()  # control: con vista previa, la miniatura aparece
	_expect(FileAccess.file_exists(thumb), "el guardado con vista previa escribe la miniatura (%s)" % thumb)
	DirAccess.remove_absolute(thumb)
	EditorInterface.mark_scene_as_unsaved()
	_plugin.call(&"_save_all_scenes")
	await _tree.create_timer(0.5).timeout
	_expect(not EDIT_SCENE in EditorInterface.get_unsaved_scenes(), "_save_all_scenes guarda la escena activa")
	_expect(not FileAccess.file_exists(thumb), "_save_all_scenes guarda sin vista previa")
	DirAccess.remove_absolute(thumb)
	await _call_text("save_scene", {})
	_expect(not FileAccess.file_exists(thumb), "la tool save_scene guarda sin vista previa")
	await _check_hunk_guards()
	await _check_scene_reject_reload()
	await _check_tool_buttons()
	await _check_find_in_files()
	await _check_inspector_state()
	await _check_dependencies()
	await _check_read_function()
	await _check_symbols()
	return failures


## m11-77: editor_state dice qué muestra el Inspector: un nodo, o un sub-recurso y de dónde sale.
func _check_inspector_state() -> void:
	await _call_text("open_scene", {"path": EDIT_SCENE})
	await _call_text("add_node", {"parent": ".", "type": "MeshInstance3D", "name": "InspectedCrate"})
	var crate := EditorInterface.get_edited_scene_root().get_node_or_null("InspectedCrate") as MeshInstance3D
	_expect(crate != null, "nodo para el Inspector")
	if crate == null:
		return
	EditorInterface.inspect_object(crate)
	await _tree.process_frame
	var state := await _call_text("editor_state", {})
	_expect(state.contains("Inspector: node InspectedCrate (MeshInstance3D)"), "editor_state: el nodo del Inspector · %s" % state)
	var box := BoxMesh.new()
	var material := StandardMaterial3D.new()
	box.material = material
	crate.mesh = box
	EditorInterface.inspect_object(material)
	await _tree.process_frame
	state = await _call_text("editor_state", {})
	_expect(state.contains("Inspector: StandardMaterial3D, not saved to its own file · comes from node InspectedCrate (MeshInstance3D), property mesh → material"), "editor_state: el sub-recurso y de dónde sale · %s" % state)
	EditorInterface.inspect_object(EditorInterface.get_edited_scene_root())
	await _call_text("remove_node", {"node_path": "InspectedCrate"})
	await _call_text("save_scene", {})


## m11-78: dependencies, hacia adelante y hacia atrás, con uids de verdad del editor.
func _check_dependencies() -> void:
	var dir := "res://tests/tmp/dependencies_check"
	_remove_tree(ProjectSettings.globalize_path(dir))
	_write(dir + "/bullet.tscn", "[gd_scene format=3]\n\n[node name=\"Bullet\" type=\"Node2D\"]\n")
	_write(dir + "/gun.gd", "extends Node2D\n\nconst Bullet := preload(\"bullet.tscn\")\n")
	var fs := EditorInterface.get_resource_filesystem()
	fs.scan()
	await _until_scanned(fs)
	var gun_uid := ResourceUID.id_to_text(ResourceLoader.get_resource_uid(dir + "/gun.gd"))
	_expect(gun_uid.begins_with("uid://"), "gun.gd tiene uid")
	# El nivel nombra el script solo por uid, como lo guarda el editor cuando la ruta cambió.
	_write(dir + "/level.tscn", "[gd_scene format=3]\n\n[ext_resource type=\"Script\" uid=\"%s\" path=\"res://old/place.gd\" id=\"1\"]\n\n[node name=\"Level\" type=\"Node2D\"]\nscript = ExtResource(\"1\")\n" % gun_uid)
	fs.scan()
	await _until_scanned(fs)
	var forward := await _call_text("dependencies", {"path": dir + "/level.tscn", "depth": 2})
	_expect(forward.contains("\n- %s/gun.gd" % dir) and forward.contains("\n  - %s/bullet.tscn" % dir) and not forward.contains("old/place.gd"), "forward por uid y el preload del script · %s" % forward)
	var reverse := await _call_text("dependencies", {"path": dir + "/bullet.tscn", "direction": "reverse", "depth": 3})
	_expect(reverse.contains("\n- %s/gun.gd (line 3)" % dir) and reverse.contains("\n  - %s/level.tscn" % dir), "reverse: el preload relativo y quién usa el script por uid · %s" % reverse)
	var bad: Dictionary = await _call("dependencies", {"path": dir, "direction": "forward"})
	_expect(bad.get("isError", false), "forward de una carpeta → error")
	var missing: Dictionary = await _call("dependencies", {"path": dir + "/nope.tscn"})
	_expect(missing.get("isError", false), "archivo que no existe → error")
	var delete_refused: Dictionary = await _call("delete_file", {"path": dir + "/bullet.tscn"})
	_expect(delete_refused.get("isError", false) and _text(delete_refused).contains("gun.gd"), "delete_file también se niega por un preload relativo · %s" % _text(delete_refused))
	_remove_tree(ProjectSettings.globalize_path(dir))
	fs.scan()
	await _until_scanned(fs)


## m11-74: find_in_files busca como «Buscar en archivos»: texto, regex, extensiones y carpeta.
func _check_find_in_files() -> void:
	var dir := "res://tests/tmp/find_check"
	_remove_tree(ProjectSettings.globalize_path(dir))
	_write(dir + "/a.gd", "extends Node\n# find-check-needle uno\nvar FindCheckNeedle := 2\n")
	_write(dir + "/b.tscn", "[gd_scene format=3]\n\n[node name=\"find-check-needle\" type=\"Node\"]\n")
	_write(dir + "/ignored/.gdignore", "")
	_write(dir + "/ignored/c.gd", "# find-check-needle oculto\n")
	var fs := EditorInterface.get_resource_filesystem()
	fs.scan()
	await _until_scanned(fs)
	var all := await _call_text("find_in_files", {"pattern": "find-check-needle", "path": dir})
	_expect(all.contains(dir + "/a.gd:2: # find-check-needle uno") and all.contains(dir + "/b.tscn:3:") and not all.contains("oculto"), "busca en .gd y .tscn, sin la carpeta con .gdignore · %s" % all)
	_expect(all.begins_with("2 matches"), "dos coincidencias · %s" % all.left(80))
	var only_scenes := await _call_text("find_in_files", {"pattern": "find-check-needle", "path": dir, "extensions": ["tscn"]})
	_expect(only_scenes.contains("b.tscn") and not only_scenes.contains("a.gd"), "solo .tscn")
	var case_hit := await _call_text("find_in_files", {"pattern": "findcheckneedle", "path": dir})
	_expect(case_hit.contains("a.gd:3:"), "sin distinguir mayúsculas por defecto")
	var case_miss := await _call_text("find_in_files", {"pattern": "findcheckneedle", "path": dir, "case_sensitive": true})
	_expect(case_miss.begins_with("No matches"), "case_sensitive · %s" % case_miss)
	var regex := await _call_text("find_in_files", {"pattern": "Needle := \\d", "path": dir, "regex": true})
	_expect(regex.contains("a.gd:3:"), "regex · %s" % regex)
	var bad: Dictionary = await _call("find_in_files", {"pattern": "(", "regex": true, "path": dir})
	_expect(bad.get("isError", false), "regex inválida → error")
	_remove_tree(ProjectSettings.globalize_path(dir))
	fs.scan()
	await _until_scanned(fs)


## m11-83: read_function lee una función por nombre, por class_name y por línea, y del Script
## Editor el texto sin guardar.
func _check_read_function() -> void:
	var dir := "res://tests/tmp/read_function_check"
	var path := dir + "/walker.gd"
	_remove_tree(ProjectSettings.globalize_path(dir))
	_write(path, "class_name ReadFunctionCheck\nextends Node\n\n## Walks.\nfunc walk(speed: float) -> float:\n\tvar doubled := speed * 2\n\treturn doubled\n\n\nclass Inner:\n\tfunc walk() -> void:\n\t\tpass\n")
	var fs := EditorInterface.get_resource_filesystem()
	fs.scan()
	await _until_scanned(fs)
	var by_path := await _call_text("read_function", {"script": path, "name": "walk"})
	_expect(by_path.begins_with(path + " · func walk · lines 4-7") and by_path.contains("    6  \tvar doubled") and not by_path.contains("unsaved"), "por ruta y nombre, del disco · %s" % by_path)
	var by_class := await _call_text("read_function", {"script": "ReadFunctionCheck", "name": "Inner.walk"})
	_expect(by_class.contains("func Inner.walk") and by_class.contains("pass"), "por class_name y clase interna · %s" % by_class)
	var by_line := await _call_text("read_function", {"script": path, "line": 7})
	_expect(by_line.contains("func walk ·"), "por línea · %s" % by_line.left(120))
	EditorInterface.edit_script(load(path))
	await _tree.process_frame
	await _tree.process_frame
	var code := EditorInterface.get_script_editor().get_current_editor().get_base_editor() as CodeEdit
	code.set_caret_line(5)
	code.set_caret_column(0)
	code.insert_text_at_caret("\tprint(\"sin guardar\")\n")
	var unsaved := await _call_text("read_function", {"script": path, "name": "walk"})
	_expect(unsaved.contains("unsaved text") and unsaved.contains("sin guardar") and unsaved.contains("lines 4-8"), "el texto sin guardar del Script Editor · %s" % unsaved)
	code.undo()
	if code.get_version() != code.get_saved_version():
		code.tag_saved_version()
	var saved := await _call_text("read_function", {"script": path, "name": "walk"})
	_expect(not saved.contains("unsaved"), "deshecho, vuelve al disco")
	var missing: Dictionary = await _call("read_function", {"script": path, "name": "run"})
	_expect(missing.get("isError", false) and str(missing).contains("Inner.walk"), "no existe: lista las que hay")
	# El script queda abierto en el Script Editor: no se borra (un archivo abierto que desaparece
	# abre un diálogo). tests/tmp está en .gitignore y la próxima corrida lo reescribe.


## m11-82: find_symbols y find_references con los archivos del filesystem del editor, el texto sin
## guardar del Script Editor y una escena con una conexión guardada; y cuánto tardan sobre el addon.
func _check_symbols() -> void:
	var dir := "res://tests/tmp/symbols_check"
	_remove_tree(ProjectSettings.globalize_path(dir))
	_write(dir + "/hero.gd", "class_name SymbolsCheckHero\nextends Node\n\nsignal symbols_landed\n\nfunc symbols_leap() -> void:\n\tsymbols_landed.emit()\n")
	_write(dir + "/fan.gd", "extends Node\n\nfunc _on_landed() -> void:\n\tget_parent().symbols_leap()\n")
	_write(dir + "/stage.tscn", "[gd_scene format=3]\n\n[node name=\"Stage\" type=\"Node\"]\n\n[connection signal=\"symbols_landed\" from=\".\" to=\".\" method=\"_on_landed\"]\n")
	var fs := EditorInterface.get_resource_filesystem()
	fs.scan()
	await _until_scanned(fs)
	var symbols := await _call_text("find_symbols", {"query": "symbols_", "path": dir})
	_expect(symbols.contains(dir + "/hero.gd:4: signal symbols_landed") and symbols.contains(dir + "/hero.gd:6: func symbols_leap"), "find_symbols en el filesystem del editor · %s" % symbols)
	var landed := await _call_text("find_references", {"name": "symbols_landed", "path": dir})
	_expect(landed.contains("hero.gd:4 [declaration]") and landed.contains("hero.gd:7 [emit]") and landed.contains("stage.tscn:5 [scene connection (signal)]"), "find_references: código y escena · %s" % landed)
	EditorInterface.edit_script(load(dir + "/fan.gd"))
	await _tree.process_frame
	await _tree.process_frame
	var code := EditorInterface.get_script_editor().get_current_editor().get_base_editor() as CodeEdit
	code.set_caret_line(code.get_line_count() - 1)
	code.set_caret_column(0)
	code.insert_text_at_caret("\tsymbols_leap()\n")
	var leap := await _call_text("find_references", {"name": "symbols_leap", "path": dir})
	_expect(leap.contains("fan.gd:4 [call]") and leap.contains("fan.gd:5 [call]"), "find_references ve el texto sin guardar · %s" % leap)
	code.undo()
	if code.get_version() != code.get_saved_version():
		code.tag_saved_version()
	# Sobre el addon entero (~320 scripts): un nombre que está en todos lados.
	var started := Time.get_ticks_msec()
	var everywhere := await _call_text("find_references", {"name": "tools", "path": "res://addons"})
	var references_ms := Time.get_ticks_msec() - started
	started = Time.get_ticks_msec()
	await _call_text("find_symbols", {"query": "_on", "path": "res://addons"})
	var symbols_ms := Time.get_ticks_msec() - started
	print("edit-check: find_references en addons %d ms, find_symbols %d ms" % [references_ms, symbols_ms])
	_expect(everywhere.contains("lines reference tools") and not everywhere.contains("stopped after"), "find_references sobre addons termina a tiempo · %s" % everywhere.left(160))
	# fan.gd queda abierto: no se borra (ver _check_read_function).


func _until_scanned(fs: EditorFileSystem) -> void:
	await _tree.process_frame
	var deadline := Time.get_ticks_msec() + 10000
	while fs.is_scanning() and Time.get_ticks_msec() < deadline:
		await _tree.process_frame


## m11-73: los botones de @export_tool_button. get_node los lista y press_tool_button los aprieta,
## por nombre o por texto; lo que imprimen está en get_output.
func _check_tool_buttons() -> void:
	_write(BUTTON_SCRIPT, BUTTON_SOURCE)
	EditorInterface.get_resource_filesystem().update_file(BUTTON_SCRIPT)
	await _tree.create_timer(0.5).timeout
	await _call_text("open_scene", {"path": EDIT_SCENE})
	await _call_text("add_node", {"parent": ".", "type": "Node", "name": "Baker"})
	await _call_text("attach_script", {"node_path": "Baker", "script_path": BUTTON_SCRIPT})
	var baker := EditorInterface.get_edited_scene_root().get_node_or_null("Baker")
	_expect(baker != null and baker.get_script() != null, "Baker con el script @tool")
	if baker == null:
		return
	var info := await _call_text("get_node", {"node_path": "Baker"})
	_expect(info.contains("Tool buttons (press_tool_button): bake_button («Bake it»), later_button («Later»)"), "get_node lista los botones · %s" % info)
	var mark := int(str(await _call_text("get_output", {})).get_slice(" ", 1))
	var pressed := await _call_text("press_tool_button", {"node_path": "Baker", "button": "bake_button"})
	_expect(pressed.contains("Pressed «Bake it» on Baker (unix time ") and pressed.contains("baked 1") and int(baker.get(&"pressed")) == 1, "press_tool_button por nombre, con lo que devuelve · %s" % pressed)
	var output := await _call_text("get_output", {"since": mark, "contains": "tool-button-check"})
	_expect(output.contains("tool-button-check: baked"), "lo que imprimió el botón está en get_output · %s" % output)
	await _call_text("press_tool_button", {"node_path": "Baker", "button": "later"})
	_expect(int(baker.get(&"pressed")) == 11, "press_tool_button por el texto; con await, devuelve al terminar (%d)" % int(baker.get(&"pressed")))
	var missing: Dictionary = await _call("press_tool_button", {"node_path": "Baker", "button": "nope"})
	_expect(missing.get("isError", false) and _text(missing).contains("bake_button («Bake it»)"), "un botón que no existe da error con los que hay")
	var none: Dictionary = await _call("press_tool_button", {"node_path": ".", "button": "x"})
	_expect(none.get("isError", false) and _text(none).contains("has no @export_tool_button"), "un nodo sin botones da error")
	await _call_text("remove_node", {"node_path": "Baker"})
	await _call_text("save_scene", {})
	DirAccess.remove_absolute(ProjectSettings.globalize_path(BUTTON_SCRIPT))


static func _preview_thumbnail(scene_path: String) -> String:
	var name := "resthumb-%s.png" % ProjectSettings.globalize_path(scene_path).md5_text()
	return EditorInterface.get_editor_paths().get_cache_dir().path_join(name)


## Guardar los settings reescribe config/features con la versión del editor que corre la prueba.
## project.godot sin lo que el editor reescribe por su cuenta: config/features (la versión) y, en
## [editor_plugins] enabled, los plugins que no están en el checkout. El editor los saca al arrancar y
## el archivo cambia en el primer guardado; pasa en CI y en los worktrees, donde addons/scope_compass
## (el tablero, que no está en el repo) no existe.
static func _without_features(text: String) -> String:
	text = RegEx.create_from_string("config/features=.*\n").sub(text, "")
	var enabled := RegEx.create_from_string("(?m)^enabled=PackedStringArray\\((.*)\\)$").search(text)
	if enabled == null:
		return text
	var kept: PackedStringArray = []
	for item: String in enabled.get_string(1).split(",", false):
		var path := item.strip_edges().trim_prefix("\"").trim_suffix("\"")
		if FileAccess.file_exists(path):
			kept.append("\"%s\"" % path)
	return text.replace(enabled.get_string(), "enabled=PackedStringArray(%s)" % ", ".join(kept))


static func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


static func _remove_tree(absolute: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for file: String in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file))
	for sub: String in DirAccess.get_directories_at(absolute):
		_remove_tree(absolute.path_join(sub))
	DirAccess.remove_absolute(absolute)


## m11-57: el diálogo de diffs muestra dos .tscn por nodos (lo que guardó el editor después de las
## tools contra la copia del fixture), con «Ver crudo» para el diff de texto y vuelta.
func _check_scene_diff(before: String, after: String) -> void:
	var dialog: AcceptDialog = _plugin.get(&"_diff_dialog")
	dialog.call(&"show_diff", "edit_fixture.tscn", "before", before, "now", after)
	var shown: String = dialog.call(&"shown_text")
	var raw_button: Button = dialog.get(&"_raw_button")
	_expect(shown.contains("Copy") and shown.contains("edit_enemies.gd") and not shown.contains("[gd_scene"),
		"el diff de una escena se ve por nodos: %s" % shown.left(400))
	_expect(raw_button.visible, "una escena ofrece «Ver crudo»")
	dialog.custom_action.emit(&"raw")
	var raw: String = dialog.call(&"shown_text")
	_expect(raw.contains("gd_scene") and raw != shown, "«Ver crudo» muestra el diff de texto")
	dialog.custom_action.emit(&"raw")
	_expect(dialog.call(&"shown_text") == shown, "y vuelve a la vista por nodos")
	dialog.call(&"show_diff", "a.gd", "before", "func a():\n\tpass\n", "now", "func b():\n\tpass\n")
	_expect(not raw_button.visible and str(dialog.call(&"shown_text")).contains("func b"), "un script sigue con el diff de texto, sin «Ver crudo»")
	dialog.hide()



## m11-34: rechazar un trozo no toca un script con cambios sin guardar en el Script Editor ni una
## escena abierta sin guardar; lo mira con lo que tiene el editor de verdad.
func _check_hunk_guards() -> void:
	var changes: Object = _plugin.get(&"_turn_changes")
	var data := {"session": "s1", "start": "x", "end": "y"}
	var rel := BATCH_SCRIPT.trim_prefix("res://")
	EditorInterface.edit_script(load(BATCH_SCRIPT))
	await _tree.process_frame
	await _tree.process_frame
	var code := EditorInterface.get_script_editor().get_current_editor().get_base_editor() as CodeEdit
	_expect(not changes.get(&"unsaved_of").call(BATCH_SCRIPT), "un script abierto sin cambios no bloquea")
	_expect(str(changes.call(&"_blocked_reason", data, rel)).is_empty(), "sin motivo para bloquear")
	code.insert_text_at_caret("# sin guardar\n")
	_expect(changes.get(&"unsaved_of").call(BATCH_SCRIPT), "un script con cambios sin guardar bloquea")
	_expect(str(changes.call(&"_blocked_reason", data, rel)).contains("unsaved changes"), "con el motivo")
	code.undo()
	if code.get_version() != code.get_saved_version():
		code.tag_saved_version()
	_expect(not changes.get(&"unsaved_of").call(BATCH_SCRIPT), "deshecho, ya no bloquea")
	EditorInterface.open_scene_from_path(EDIT_SCENE)
	EditorInterface.mark_scene_as_unsaved()
	_expect(changes.get(&"unsaved_of").call(EDIT_SCENE), "una escena abierta sin guardar bloquea")
	EditorInterface.save_scene()
	_expect(not changes.get(&"unsaved_of").call(EDIT_SCENE), "guardada, ya no")


## m11-34: rechazar una propiedad de una escena abierta en el editor. La escena vive en una carpeta
## que los snapshots ven (tests/tmp está en .gitignore) y se borra al terminar. El agente la cambia
## con sus tools y la guarda; rechazar la propiedad deja el árbol abierto con el valor de antes, sin
## diálogo de «cambió en disco» ni la escena marcada sin guardar, y Deshacer lo vuelve.
func _check_scene_reject_reload() -> void:
	var folder := "res://tests/m11_34_fixture"
	var scene_path := folder + "/reject_scene.tscn"
	var rel := scene_path.trim_prefix("res://")
	var snapshots: Object = _plugin.get(&"_turn_snapshots")
	var changes: Object = _plugin.get(&"_turn_changes")
	if snapshots == null or not snapshots.get(&"available"):
		failures.append("sin snapshots de git en el proyecto: no se puede probar el rechazo por nodo")
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var file := FileAccess.open(scene_path, FileAccess.WRITE)
	# m11-59: Coin tiene una textura (sub_resource) con un gradiente de un archivo (ext_resource).
	var gradient := Gradient.new()
	gradient.set_color(0, Color.RED)
	ResourceSaver.save(gradient, folder + "/gradient.tres")
	file.store_string("[gd_scene format=3]\n\n[ext_resource type=\"Gradient\" path=\"%s\" id=\"1_g\"]\n\n[sub_resource type=\"GradientTexture1D\" id=\"GradientTexture1D_c\"]\ngradient = ExtResource(\"1_g\")\n\n[node name=\"Root\" type=\"Node2D\" unique_id=1]\n\n[node name=\"Box\" type=\"Node2D\" parent=\".\" unique_id=2]\nposition = Vector2(1, 2)\n\n[node name=\"Coin\" type=\"Sprite2D\" parent=\".\" unique_id=3]\ntexture = SubResource(\"GradientTexture1D_c\")\n\n[node name=\"End\" type=\"Node\" parent=\".\" unique_id=4]\n" % (folder + "/gradient.tres"))
	file.close()
	EditorInterface.get_resource_filesystem().update_file(scene_path)
	await _tree.create_timer(0.5).timeout
	EditorInterface.open_scene_from_path(scene_path)
	await _tree.process_frame
	var session := "s1"
	var start: String = await snapshots.call(&"take", session)
	await _call_text("set_properties", {"node_path": "Box", "properties": {"position": [5, 2]}})
	await _call_text("save_scene", {})
	var end: String = await snapshots.call(&"take", session)
	var data := {"session": session, "start": start, "end": end, "files": [{"path": rel, "status": "M", "added": 1, "removed": 1}]}
	var items: Array = await changes.call(&"file_hunks", data, rel)
	var index := -1
	for item: Dictionary in items:
		if str(item.scene.label) == "~ Box · position":
			index = int(item.index)
	_expect(index >= 0, "el cambio de posición está en la lista por nodo: %s" % [items.map(func(i: Dictionary) -> String: return str(i.scene.label))])
	if index >= 0:
		var error: String = await changes.call(&"reject_hunk", data, rel, index)
		_expect(error.is_empty(), "rechazar la posición: %s" % error)
		await _tree.process_frame
		await _tree.process_frame
		var root := EditorInterface.get_edited_scene_root()
		var box := root.get_node_or_null("Box") as Node2D if root and root.scene_file_path == scene_path else null
		_expect(box != null and box.position == Vector2(1, 2), "el árbol abierto muestra el valor de antes: %s" % [box.position if box else "sin Box"])
		_expect(not scene_path in EditorInterface.get_unsaved_scenes(), "la escena no queda marcada sin guardar")
		_expect(_disk_dialogs().is_empty(), "sin diálogo de «cambió en disco»: %s" % [_disk_dialogs()])
		var payload := {"data": data, "path": rel, "index": index}
		await changes.call(&"undo_hunk", payload)
		await _tree.process_frame
		await _tree.process_frame
		root = EditorInterface.get_edited_scene_root()
		box = root.get_node_or_null("Box") as Node2D if root and root.scene_file_path == scene_path else null
		_expect(box != null and box.position == Vector2(5, 2), "Deshacer vuelve a la posición del turno: %s" % [box.position if box else "sin Box"])
		_expect(_disk_dialogs().is_empty(), "tampoco al deshacer")
	await _check_removed_node_back(snapshots, changes, scene_path, rel)
	if EditorInterface.get_edited_scene_root() and EditorInterface.get_edited_scene_root().scene_file_path == scene_path:
		EditorInterface.close_scene()
	await _tree.process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(scene_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(scene_path + ".uid"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder + "/gradient.tres"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	EditorInterface.get_resource_filesystem().scan()


## m11-59: el turno borra Coin (Godot se lleva su textura y el gradiente del archivo); rechazarlo lo
## devuelve entre Box y End con su textura y su gradiente, recargado sin diálogos; deshacer lo saca.
func _check_removed_node_back(snapshots: Object, changes: Object, scene_path: String, rel: String) -> void:
	var session := "s1"
	var start: String = await snapshots.call(&"take", session)
	await _call_text("remove_node", {"node_path": "Coin"})
	await _call_text("save_scene", {})
	var end: String = await snapshots.call(&"take", session)
	_expect(not FileAccess.get_file_as_string(scene_path).contains("ext_resource"), "al borrar Coin, Godot no guarda el gradiente")
	var data := {"session": session, "start": start, "end": end, "files": [{"path": rel, "status": "M", "added": 0, "removed": 8}]}
	var items: Array = await changes.call(&"file_hunks", data, rel)
	var index := -1
	for item: Dictionary in items:
		if str(item.scene.label) == "− Coin" and item.scene.rejectable and not item.stale:
			index = int(item.index)
	_expect(index >= 0, "el nodo borrado se puede rechazar: %s" % [items.map(func(i: Dictionary) -> String: return str(i.scene.label))])
	if index < 0:
		return
	var error: String = await changes.call(&"reject_hunk", data, rel, index)
	_expect(error.is_empty(), "rechazar el borrado: %s" % error)
	await _tree.process_frame
	await _tree.process_frame
	var root := EditorInterface.get_edited_scene_root()
	var coin := root.get_node_or_null("Coin") as Sprite2D if root and root.scene_file_path == scene_path else null
	_expect(coin != null and coin.get_index() == 1, "Coin vuelve entre Box y End: %s" % [coin.get_index() if coin else "sin Coin"])
	var texture := coin.texture as GradientTexture1D if coin else null
	_expect(texture != null and texture.gradient != null and texture.gradient.get_color(0) == Color.RED, "con su textura y su gradiente")
	_expect(not scene_path in EditorInterface.get_unsaved_scenes(), "la escena no queda sin guardar")
	_expect(_disk_dialogs().is_empty(), "sin diálogo de «cambió en disco»: %s" % [_disk_dialogs()])
	await changes.call(&"undo_hunk", {"data": data, "path": rel, "index": index})
	await _tree.process_frame
	await _tree.process_frame
	root = EditorInterface.get_edited_scene_root()
	_expect(root != null and root.get_node_or_null("Coin") == null, "Deshacer lo vuelve a sacar")
	_expect(not FileAccess.get_file_as_string(scene_path).contains("ext_resource"), "y se lleva los recursos que trajo")


## Los diálogos visibles del editor que hablan de archivos cambiados en disco.
func _disk_dialogs() -> Array[String]:
	var found: Array[String] = []
	for node: Node in EditorInterface.get_base_control().find_children("*", "AcceptDialog", true, false):
		var dialog := node as AcceptDialog
		if dialog.visible and (dialog.dialog_text.to_lower().contains("disk") or dialog.title.to_lower().contains("disk")):
			found.append(dialog.title + ": " + dialog.dialog_text.left(80))
	return found
