@tool
extends RefCounted
## Tools de edición (spec §6): grupo edit_scene (add_node, add_nodes, duplicate_node,
## set_properties, remove_node, reparent_node, rename_node, connect_signal, instantiate_scene,
## open_scene, save_scene) y
## edit_files (create_scene, attach_script). Cada tool que cambia la escena es una sola acción de
## EditorUndoRedoManager y devuelve el nombre del paso de undo.

const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const UntrustedText := preload("res://addons/forge_anvil_common/mcp/untrusted_text.gd")
const WriteTargets := preload("../write_targets.gd")
const SceneAccess := preload("scene_access.gd")
const ValueCoercion := preload("value_coercion.gd")
const EditorUndo := preload("../../editor/editor_undo.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const ProtectedPaths := preload("res://addons/forge_anvil_common/core/protected_paths.gd")

const ACTION_PREFIX := "Agent: "
const SCENE_ARG := {"type": "string", "description": "res://…tscn scene; opened if it is not the current one (default: the open one)"}
## Tope de nodos por add_nodes: un árbol más grande se arma en varias llamadas.
const BATCH_LIMIT := 200
## position, rotation_degrees y scale de instantiate_scene (m11-86): un array de números (sin tipos
## unión en el schema: algunos clientes MCP los rechazan); [n] es un número suelto.
const TRANSFORM_ARG := {"type": "array", "items": {"type": "number"}}
## Modelos importados que instantiate_scene acepta además de .tscn/.scn (m11-86).
const MODEL_EXTENSIONS: PackedStringArray = ["glb", "gltf", "blend", "obj", "fbx"]

## Callable(tool_name: String, args: Dictionary, undo_info: Dictionary): cada acción commiteada.
var on_action: Callable


func tools() -> Array:
	var scene := ToolGroups.GROUP_EDIT_SCENE
	var files := ToolGroups.GROUP_EDIT_FILES
	return WriteTargets.declare([
		McpTool.create("add_node", scene,
			"Adds a node to the open scene (with undo). `type` is a Godot class or a project class_name. `properties` uses Inspector property names; vectors as [x, y], colors as \"#rrggbb\", resources as res:// paths.",
			{
				"parent": {"type": "string", "description": "NodePath of the parent (\".\" = root)"},
				"type": {"type": "string"},
				"name": {"type": "string"},
				"properties": {"type": "object"},
				"scene": SCENE_ARG,
			}, ["parent", "type", "name"], _add_node),
		McpTool.create("add_nodes", scene,
			"Builds a whole subtree in ONE call and ONE undo step: nested nodes with type, properties, script, groups and instanced scenes. Prefer it over many add_node calls when building a scene. Each item of `nodes` is {name, type | scene (res://…tscn to instance), properties?, script? (res://…gd, created if missing), groups?, children?: [items]}. Nothing is created if any item is invalid.",
			{
				"parent": {"type": "string", "description": "NodePath of the parent (\".\" = root)"},
				"nodes": {"type": "array", "description": "Top-level items; each may have `children`"},
				"scene": SCENE_ARG,
			}, ["parent", "nodes"], _add_nodes),
		McpTool.create("duplicate_node", scene,
			"Duplicates a node with its children, script, groups, properties and the signal connections between them (with undo). The copy goes right after the original, or under `new_parent`.",
			{"node_path": {"type": "string"}, "new_name": {"type": "string"}, "new_parent": {"type": "string"}, "scene": SCENE_ARG},
			["node_path"], _duplicate_node),
		McpTool.create("set_properties", scene,
			"Changes properties of a node (with undo, a single step). Returns the old and new values.",
			{"node_path": {"type": "string"}, "properties": {"type": "object"}, "scene": SCENE_ARG},
			["node_path", "properties"], _set_properties),
		McpTool.create("remove_node", scene, "Deletes a node and its children (with undo). Does not delete the root.",
			{"node_path": {"type": "string"}, "scene": SCENE_ARG}, ["node_path"], _remove_node),
		McpTool.create("reparent_node", scene, "Moves a node under another parent (with undo). Keeps the global transform unless keep_global_transform=false.",
			{"node_path": {"type": "string"}, "new_parent": {"type": "string"}, "keep_global_transform": {"type": "boolean"}, "scene": SCENE_ARG},
			["node_path", "new_parent"], _reparent_node),
		McpTool.create("rename_node", scene, "Renames a node (with undo).",
			{"node_path": {"type": "string"}, "new_name": {"type": "string"}, "scene": SCENE_ARG},
			["node_path", "new_name"], _rename_node),
		McpTool.create("connect_signal", scene,
			"Connects a signal persistently (saved in the scene, with undo). If the method does not exist in the target's script, it warns you: create it by editing the script.",
			{"from": {"type": "string"}, "signal": {"type": "string"}, "to": {"type": "string"}, "method": {"type": "string"}, "scene": SCENE_ARG},
			["from", "signal", "to", "method"], _connect_signal),
		# Grupo Editar escenas (m11-73): es el botón que el proyecto puso en el inspector para quien edita;
		# corre su código como si lo apretara el usuario.
		McpTool.create("press_tool_button", scene,
			"Presses a button that a @tool script added to the inspector with @export_tool_button (a bake, a generate, a rebuild), as if the user clicked it. get_node lists a node's buttons. Returns what the button returned; what it printed is in get_output. A button that awaits returns when it finishes.",
			{"node_path": {"type": "string"}, "button": {"type": "string", "description": "The property name of the @export_tool_button (or its text in the inspector)"}, "scene": SCENE_ARG},
			["node_path", "button"], _press_tool_button),
		McpTool.create("instantiate_scene", scene, "Instances a scene as a child of `parent`, in one undo step: a .tscn or an imported 3D model (.glb, .gltf, .blend, .obj; bring an outside file in with import_model first). `position`, `rotation_degrees` and `scale` place it: [x, y, z] for 3D, [x, y] for 2D (rotation_degrees of a 2D node is [degrees]); scale [n] scales evenly.",
			{"parent": {"type": "string"}, "scene_path": {"type": "string"}, "name": {"type": "string"}, "position": TRANSFORM_ARG, "rotation_degrees": TRANSFORM_ARG, "scale": TRANSFORM_ARG, "scene": SCENE_ARG},
			["parent", "scene_path"], _instantiate_scene),
		# Leer (m11-71): abrir una pestaña del editor no cambia el proyecto.
		McpTool.create("open_scene", ToolGroups.GROUP_READ, "Opens a scene in the editor (or makes it the current one).",
			{"path": {"type": "string"}}, ["path"], _open_scene),
		McpTool.create("save_scene", scene, "Saves the current scene (or the given one, which must be open).",
			{"path": {"type": "string"}}, [], _save_scene),
		McpTool.create("create_scene", files,
			"Creates and saves a new .tscn with a root node, optionally with its script (.gd or .cs; created with `extends <root_type>`, or as a C# partial class, if it does not exist) and root properties, including the script's exported variables. Never write a .tscn by hand. Does not open it: use open_scene to add children.",
			{"path": {"type": "string"}, "root_type": {"type": "string"}, "root_name": {"type": "string"},
				"script_path": {"type": "string"}, "properties": {"type": "object"}},
			["path", "root_type", "root_name"], _create_scene),
		McpTool.create("attach_script", files,
			"Attaches a script (.gd, or .cs in the .NET editor) to a node (with undo). If the file does not exist, creates it: `extends <node type>`, or for C# a partial class named like the file that inherits the node type.",
			{"node_path": {"type": "string"}, "script_path": {"type": "string"}, "scene": SCENE_ARG},
			["node_path", "script_path"], _attach_script),
	], {
		"add_node": WriteTargets.scene, "add_nodes": WriteTargets.scene, "duplicate_node": WriteTargets.scene,
		"set_properties": WriteTargets.scene, "remove_node": WriteTargets.scene, "reparent_node": WriteTargets.scene,
		"rename_node": WriteTargets.scene, "connect_signal": WriteTargets.scene, "instantiate_scene": WriteTargets.scene,
		"open_scene": WriteTargets.nothing,
		"save_scene": func(args: Dictionary) -> PackedStringArray:
			var path := WriteTargets.keys(args, ["path"])
			return path if not path.is_empty() else WriteTargets.scene({}),
		"create_scene": func(args: Dictionary) -> PackedStringArray: return WriteTargets.keys(args, ["path", "script_path"]),
		"attach_script": func(args: Dictionary) -> PackedStringArray: return WriteTargets.scene(args) + WriteTargets.keys(args, ["script_path"]),
	})


# --- tools ---------------------------------------------------------------------------------------

func _add_node(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var parent := SceneAccess.find_node(root, str(args.parent))
	if parent == null:
		return _missing(root, str(args.parent))
	var node_name := str(args.name).validate_node_name()
	if node_name.is_empty():
		return McpTool.error("`name` cannot be empty.")
	if parent.has_node(NodePath(node_name)):
		return McpTool.error("%s already has a child named %s." % [SceneAccess.relative_path(root, parent), node_name])
	var created := _instantiate_type(str(args.type))
	if created is String:
		return McpTool.error(created)
	var node: Node = created
	node.name = node_name
	var applied: PackedStringArray = []
	var properties: Dictionary = args.get("properties", {}) if args.get("properties") is Dictionary else {}
	for property: String in properties:
		var result := ValueCoercion.coerce(node, property, properties[property])
		if not result.ok:
			node.free()
			return McpTool.error(result.error)
		node.set(property, result.value)
		applied.append("%s=%s" % [property, SceneAccess.format_value(result.value)])
	var action := ACTION_PREFIX + "add %s" % node_name
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(parent, &"add_child", node, true)
	undo_redo.add_do_method(node, &"set_owner", root)
	undo_redo.add_do_reference(node)
	undo_redo.add_undo_method(parent, &"remove_child", node)
	undo_redo.commit_action()
	_select(node)
	_record("add_node", args, action, root)
	var text := "Created %s (%s) under %s." % [SceneAccess.relative_path(root, node), node.get_class(), SceneAccess.relative_path(root, parent)]
	if not applied.is_empty():
		text += " Properties: %s." % ", ".join(applied)
	return _done(text, action)


func _add_nodes(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var parent := SceneAccess.find_node(root, str(args.parent))
	if parent == null:
		return _missing(root, str(args.parent))
	var items: Array = args.nodes
	if items.is_empty():
		return McpTool.error("`nodes` is empty.")
	var created: Array[Node] = []  # padres antes que hijos, para asignar owners en orden
	var tops: Array[Node] = []
	var summary: PackedStringArray = []
	var taken := {}
	for child: Node in parent.get_children():
		taken[String(child.name)] = true
	for item: Variant in items:
		var built: Variant = _build_item(item, String(parent.name), taken, created, summary, 0)
		if built is String:
			for node: Node in tops:
				node.free()
			return McpTool.error(built + " Nothing was created.")
		tops.append(built)
		if created.size() > BATCH_LIMIT:
			for node: Node in tops:
				node.free()
			return McpTool.error("More than %d nodes in one call: split the tree in several add_nodes calls. Nothing was created." % BATCH_LIMIT)
	var action := ACTION_PREFIX + "add %d nodes under %s" % [created.size(), parent.name]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	for top: Node in tops:
		undo_redo.add_do_method(parent, &"add_child", top, true)
		undo_redo.add_do_reference(top)
	for node: Node in created:
		undo_redo.add_do_method(node, &"set_owner", root)
	for top: Node in tops:
		undo_redo.add_undo_method(parent, &"remove_child", top)
	undo_redo.commit_action()
	_select(tops[0])
	_record("add_nodes", args, action, root)
	return _done("Created %d nodes under %s:\n%s" % [created.size(), SceneAccess.relative_path(root, parent), "\n".join(summary)], action)


## Arma un item de add_nodes (y sus hijos) fuera del árbol. Devuelve el Node o el error, con la
## ruta del item. `taken`: nombres ya usados entre los hermanos.
func _build_item(item: Variant, parent_label: String, taken: Dictionary, created: Array[Node], summary: PackedStringArray, depth: int) -> Variant:
	if not item is Dictionary:
		return "Each item of `nodes` must be an object (under %s)." % parent_label
	var data: Dictionary = item
	for key: String in data:
		if not key in ["name", "type", "scene", "properties", "script", "groups", "children"]:
			return "Unknown key '%s' in an item under %s. Valid: name, type, scene, properties, script, groups, children." % [key, parent_label]
	var node_name := str(data.get("name", "")).validate_node_name()
	if node_name.is_empty():
		return "An item under %s has no `name`." % parent_label
	var label := "%s/%s" % [parent_label, node_name]
	if taken.has(node_name):
		return "%s: there is already a node named %s there." % [label, node_name]
	var node: Node
	var scene_path := str(data.get("scene", ""))
	if not scene_path.is_empty():
		if data.has("type"):
			return "%s: use either `type` or `scene`, not both." % label
		if not ResourceLoader.exists(scene_path, "PackedScene"):
			return "%s: the scene %s does not exist." % [label, scene_path]
		var packed := load(scene_path) as PackedScene
		node = packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) if packed else null
		if node == null:
			return "%s: could not instantiate %s." % [label, scene_path]
	else:
		var made := _instantiate_type(str(data.get("type", "")))
		if made is String:
			return "%s: %s" % [label, made if data.has("type") else "missing `type` (or `scene`)."]
		node = made
	node.name = node_name
	var script_path := str(data.get("script", ""))
	if not script_path.is_empty():
		var loaded: Variant = _load_or_create_script(script_path, node)
		if loaded is String:
			node.free()
			return "%s: %s" % [label, loaded]
		node.set_script(loaded)
	var properties: Variant = data.get("properties", {})
	if not properties is Dictionary:
		node.free()
		return "%s: `properties` must be an object." % label
	for property: String in properties:
		var result := ValueCoercion.coerce(node, property, properties[property])
		if not result.ok:
			node.free()
			return "%s: %s" % [label, result.error]
		node.set(property, result.value)
	var groups: Variant = data.get("groups", [])
	if not groups is Array:
		node.free()
		return "%s: `groups` must be an array of names." % label
	for group: Variant in groups:
		node.add_to_group(str(group), true)
	taken[node_name] = true
	created.append(node)
	var details: PackedStringArray = [scene_path if not scene_path.is_empty() else node.get_class()]
	if not script_path.is_empty():
		details.append(script_path.get_file())
	summary.append("%s%s (%s)" % ["  ".repeat(depth), node_name, ", ".join(details)])
	var children: Variant = data.get("children", [])
	if not children is Array:
		node.free()
		return "%s: `children` must be an array." % label
	var child_names := {}
	for child: Node in node.get_children():
		child_names[String(child.name)] = true
	for child_item: Variant in children:
		var child: Variant = _build_item(child_item, label, child_names, created, summary, depth + 1)
		if child is String:
			node.free()
			return child
		node.add_child(child, true)
	return node


func _duplicate_node(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	if node == root:
		return McpTool.error("Cannot duplicate the scene root: instance its scene instead.")
	var parent := node.get_parent()
	var new_parent_path := McpTool.str_arg(args, "new_parent")
	if not new_parent_path.is_empty():
		parent = SceneAccess.find_node(root, new_parent_path)
		if parent == null:
			return _missing(root, new_parent_path)
		if parent == node or node.is_ancestor_of(parent):
			return McpTool.error("Cannot put the copy inside the original.")
	var wanted := McpTool.str_arg(args, "new_name").validate_node_name()
	var copy_name := wanted if not wanted.is_empty() else _free_name(parent, String(node.name))
	if parent.has_node(NodePath(copy_name)):
		return McpTool.error("%s already has a child named %s." % [SceneAccess.relative_path(root, parent), copy_name])
	var copy := node.duplicate(Node.DUPLICATE_SIGNALS | Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS | Node.DUPLICATE_USE_INSTANTIATION)
	if copy == null:
		return McpTool.error("Could not duplicate %s." % node.name)
	copy.name = copy_name
	# Los nodos del original que son de la escena: su copia (misma ruta relativa) también.
	var owned: Array[Node] = [copy]
	for original: Node in node.find_children("*", "", true, false):
		if original.owner == root:
			var twin := copy.get_node_or_null(node.get_path_to(original))
			if twin:
				owned.append(twin)
	var action := ACTION_PREFIX + "duplicate %s" % node.name
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(parent, &"add_child", copy, true)
	if parent == node.get_parent():
		undo_redo.add_do_method(parent, &"move_child", copy, node.get_index() + 1)
	for owned_node: Node in owned:
		undo_redo.add_do_method(owned_node, &"set_owner", root)
	undo_redo.add_do_reference(copy)
	undo_redo.add_undo_method(parent, &"remove_child", copy)
	undo_redo.commit_action()
	_select(copy)
	_record("duplicate_node", args, action, root)
	return _done("Duplicated %s as %s (%d nodes)." % [SceneAccess.relative_path(root, node), SceneAccess.relative_path(root, copy), owned.size()], action)


func _set_properties(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	var properties: Dictionary = args.properties
	if properties.is_empty():
		return McpTool.error("`properties` is empty.")
	var changes: Array = []
	for property: String in properties:
		var result := ValueCoercion.coerce(node, property, properties[property])
		if not result.ok:
			return McpTool.error(result.error)
		changes.append([property, node.get(property), result.value])
	var action := ACTION_PREFIX + "set %s on %s" % [", ".join(PackedStringArray(properties.keys())), node.name]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	for change: Array in changes:
		undo_redo.add_do_property(node, change[0], change[2])
		undo_redo.add_undo_property(node, change[0], change[1])
	undo_redo.commit_action()
	_record("set_properties", args, action, root)
	var lines: PackedStringArray = []
	for change: Array in changes:
		lines.append("%s: %s → %s" % [change[0], SceneAccess.format_value(change[1]), SceneAccess.format_value(node.get(change[0]))])
	return _done("%s:\n%s" % [SceneAccess.relative_path(root, node), "\n".join(lines)], action)


func _remove_node(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	if node == root:
		return McpTool.error("Cannot delete the scene root.")
	var parent := node.get_parent()
	var owned := _owned_subtree(root, node)
	var action := ACTION_PREFIX + "delete %s" % node.name
	var path_text := SceneAccess.relative_path(root, node)
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(parent, &"remove_child", node)
	undo_redo.add_undo_method(parent, &"add_child", node, true)
	undo_redo.add_undo_method(parent, &"move_child", node, node.get_index())
	for owned_node: Node in owned:
		undo_redo.add_undo_method(owned_node, &"set_owner", root)
	undo_redo.add_undo_reference(node)
	undo_redo.commit_action()
	_record("remove_node", args, action, root)
	return _done("Deleted %s (and %d child nodes)." % [path_text, owned.size() - 1], action)


func _reparent_node(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	var new_parent := SceneAccess.find_node(root, str(args.new_parent))
	if new_parent == null:
		return _missing(root, str(args.new_parent))
	if node == root:
		return McpTool.error("Cannot move the scene root.")
	if new_parent == node or node.is_ancestor_of(new_parent):
		return McpTool.error("Cannot move a node inside itself.")
	if new_parent.has_node(NodePath(String(node.name))) and new_parent != node.get_parent():
		return McpTool.error("%s already has a child named %s." % [SceneAccess.relative_path(root, new_parent), node.name])
	var keep: bool = args.get("keep_global_transform", true) != false
	var old_parent := node.get_parent()
	var old_index := node.get_index()
	var owned := _owned_subtree(root, node)
	var action := ACTION_PREFIX + "move %s to %s" % [node.name, new_parent.name]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(node, &"reparent", new_parent, keep)
	for owned_node: Node in owned:
		undo_redo.add_do_method(owned_node, &"set_owner", root)
	undo_redo.add_undo_method(node, &"reparent", old_parent, keep)
	undo_redo.add_undo_method(old_parent, &"move_child", node, old_index)
	for owned_node: Node in owned:
		undo_redo.add_undo_method(owned_node, &"set_owner", root)
	undo_redo.commit_action()
	_record("reparent_node", args, action, root)
	return _done("Now %s." % SceneAccess.relative_path(root, node), action)


func _rename_node(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	var new_name := str(args.new_name).validate_node_name()
	if new_name.is_empty():
		return McpTool.error("`new_name` cannot be empty.")
	if node != root and node.get_parent().has_node(NodePath(new_name)):
		return McpTool.error("There is already a sibling named %s." % new_name)
	var old_name := String(node.name)
	var action := ACTION_PREFIX + "rename %s to %s" % [old_name, new_name]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_property(node, &"name", new_name)
	undo_redo.add_undo_property(node, &"name", old_name)
	undo_redo.commit_action()
	_record("rename_node", args, action, root)
	return _done("Renamed: %s." % SceneAccess.relative_path(root, node), action)


func _connect_signal(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var source := SceneAccess.find_node(root, str(args.from))
	if source == null:
		return _missing(root, str(args.from))
	var target := SceneAccess.find_node(root, str(args.to))
	if target == null:
		return _missing(root, str(args.to))
	var signal_name := str(args.signal)
	if not source.has_signal(signal_name):
		var names: PackedStringArray = []
		for info: Dictionary in source.get_signal_list():
			names.append(info.name)
		return McpTool.error("%s (%s) has no signal '%s'. Signals: %s." % [source.name, source.get_class(), signal_name, ", ".join(names)])
	var method := str(args.method)
	var callable := Callable(target, method)
	if source.is_connected(signal_name, callable):
		return McpTool.error("The signal is already connected.")
	var action := ACTION_PREFIX + "connect %s.%s → %s::%s" % [source.name, signal_name, target.name, method]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(source, &"connect", signal_name, callable, CONNECT_PERSIST)
	undo_redo.add_undo_method(source, &"disconnect", signal_name, callable)
	undo_redo.commit_action()
	_record("connect_signal", args, action, root)
	var text := "Connected %s.%s → %s::%s (persistent)." % [SceneAccess.relative_path(root, source), signal_name, SceneAccess.relative_path(root, target), method]
	if not target.has_method(method):
		text += " Note: %s has no method %s; add it to its script." % [target.name, method]
	return _done(text, action)


func _instantiate_scene(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var parent := SceneAccess.find_node(root, str(args.parent))
	if parent == null:
		return _missing(root, str(args.parent))
	var scene_path := str(args.scene_path)
	if scene_path == root.scene_file_path:
		return McpTool.error("Cannot instance a scene inside itself.")
	if not ResourceLoader.exists(scene_path, "PackedScene"):
		if scene_path.get_extension().to_lower() in MODEL_EXTENSIONS and FileAccess.file_exists(scene_path):
			return McpTool.error("%s is not imported as a scene yet: wait for the import (editor_wait with idle) or check get_errors." % scene_path)
		if scene_path.get_extension().to_lower() in MODEL_EXTENSIONS and not scene_path.begins_with("res://"):
			return McpTool.error("%s is outside the project: bring it in with import_model first." % scene_path)
		return McpTool.error("The scene %s does not exist." % scene_path)
	var packed := load(scene_path) as PackedScene
	var instance := packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) if packed else null
	if instance == null:
		return McpTool.error("Could not instantiate %s." % scene_path)
	var placed := place_instance(instance, args)
	if not placed.is_empty():
		instance.free()
		return McpTool.error(placed)
	var wanted := str(args.get("name", "")).validate_node_name()
	if not wanted.is_empty():
		instance.name = wanted
	if parent.has_node(NodePath(String(instance.name))):
		var base := String(instance.name)
		var index := 2
		while parent.has_node(NodePath("%s%d" % [base, index])):
			index += 1
		instance.name = "%s%d" % [base, index]
	var action := ACTION_PREFIX + "instance %s" % scene_path.get_file()
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(parent, &"add_child", instance, true)
	undo_redo.add_do_method(instance, &"set_owner", root)
	undo_redo.add_do_reference(instance)
	undo_redo.add_undo_method(parent, &"remove_child", instance)
	undo_redo.commit_action()
	_select(instance)
	_record("instantiate_scene", args, action, root)
	var where := ""
	for property: String in ["position", "rotation_degrees", "scale"]:
		if args.has(property):
			where += " %s %s" % [property, instance.get(property)]
	return _done("Instanced %s as %s%s." % [scene_path, SceneAccess.relative_path(root, instance), ("," + where) if not where.is_empty() else ""], action)


## Aplica position, rotation_degrees y scale de `args` a una instancia nueva (antes de agregarla, así
## queda en el mismo paso de undo). "" o el error.
static func place_instance(instance: Node, args: Dictionary) -> String:
	for property: String in ["position", "rotation_degrees", "scale"]:
		if not args.has(property):
			continue
		var value: Variant = args[property]
		if value is Array and (value as Array).size() == 1:
			value = value[0]
		var info := ValueCoercion.property_info(instance, property)
		if info.is_empty():
			return "%s (%s) has no %s: only a Node3D, Node2D or Control root can be placed." % [instance.name, instance.get_class(), property]
		# Un número en scale escala parejo; en position o en la rotación de 3D no alcanza.
		if (value is float or value is int) and property == "scale":
			value = Vector3.ONE * float(value) if info.type == TYPE_VECTOR3 else Vector2.ONE * float(value)
		if value is Array and info.type == TYPE_VECTOR3 and (value as Array).size() != 3:
			return "%s needs [x, y, z] for this 3D node." % property
		if value is Array and info.type == TYPE_VECTOR2 and (value as Array).size() != 2:
			return "%s needs [x, y] for this 2D node." % property
		var result := ValueCoercion.coerce(instance, property, value)
		if not result.ok:
			return result.error
		instance.set(property, result.value)
	return ""


func _open_scene(args: Dictionary) -> Dictionary:
	var path := str(args.path)
	if not ResourceLoader.exists(path, "PackedScene"):
		return McpTool.error("The scene %s does not exist." % path)
	EditorInterface.open_scene_from_path(path)
	var root := EditorInterface.get_edited_scene_root()
	if root == null or root.scene_file_path != path:
		return McpTool.error("The editor could not open %s (is it broken? try get_errors)." % path)
	return McpTool.text("Opened %s (root %s, %s)." % [path, root.name, root.get_class()])


func _save_scene(args: Dictionary) -> Dictionary:
	var path := McpTool.str_arg(args, "path")
	if not path.is_empty():
		if not path in EditorInterface.get_open_scenes():
			return McpTool.error("%s is not open. Open scenes: %s." % [path, ", ".join(EditorInterface.get_open_scenes())])
		EditorInterface.open_scene_from_path(path)
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return McpTool.error("There is no open scene.")
	if root.scene_file_path.is_empty():
		return McpTool.error("The current scene was never saved: it has no path. Create one with create_scene.")
	var scene_path := root.scene_file_path
	if not DirAccess.dir_exists_absolute(scene_path.get_base_dir()):
		return McpTool.error("Could not save %s: its folder does not exist." % scene_path)
	save_without_preview(scene_path)
	if scene_path in EditorInterface.get_unsaved_scenes():
		return McpTool.error("Could not save %s (see get_errors)." % scene_path)
	return McpTool.text("Saved %s." % scene_path)


## Guarda la escena editada sin la vista previa. En 4.7.2 el guardado con vista previa (el de Ctrl+S,
## save_scene() y save_scene_as(path)) puede dejar «p_I->data != this» en list.h (sin el addon, en cada guardado), y en
## sesiones donde un agente modifica el proyecto el editor se cayó después (m17-01, D60). Este
## camino emite scene_saved igual, así que EditorSync no lo toma por un cambio del agente.
static func save_without_preview(scene_path: String) -> void:
	EditorInterface.save_scene_as(scene_path, false)


func _create_scene(args: Dictionary) -> Dictionary:
	var check := ProtectedPaths.validate_res_write(str(args.path))
	if not check.error.is_empty():
		return McpTool.error(check.error)
	var path: String = check.path
	if path.get_extension() not in ["tscn", "scn"]:
		return McpTool.error("`path` must be res://…tscn.")
	if FileAccess.file_exists(path):
		return McpTool.error("%s already exists: it is not overwritten. Open it with open_scene." % path)
	var created := _instantiate_type(str(args.root_type))
	if created is String:
		return McpTool.error(created)
	var root: Node = created
	root.name = str(args.root_name).validate_node_name()
	if root.name.is_empty():
		root.free()
		return McpTool.error("`root_name` cannot be empty.")
	var script_path := McpTool.str_arg(args, "script_path")
	var created_script := false
	if not script_path.is_empty():
		created_script = not FileAccess.file_exists(script_path)
		var loaded: Variant = _load_or_create_script(script_path, root)
		if loaded is String:
			root.free()
			return McpTool.error(loaded)
		root.set_script(loaded)
	var properties: Dictionary = args.get("properties") if args.get("properties") is Dictionary else {}
	for property: String in properties:
		var result := ValueCoercion.coerce(root, property, properties[property])
		if not result.ok:
			root.free()
			return McpTool.error(result.error)
		root.set(property, result.value)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var packed := PackedScene.new()
	var error := packed.pack(root)
	if error == OK:
		error = ResourceSaver.save(packed, path)
	root.free()
	if error != OK:
		return McpTool.error("Could not save %s: %s." % [path, error_string(error)])
	EditorInterface.get_resource_filesystem().update_file(path)
	var extras := ""
	if not script_path.is_empty():
		extras += ", script %s%s" % [script_path, " (created)" if created_script else ""]
	if not properties.is_empty():
		extras += ", properties %s" % ", ".join(PackedStringArray(properties.keys()))
	return McpTool.text("Created %s with root %s (%s)%s. Open it with open_scene to edit it." % [path, args.root_name, args.root_type, extras])


func _attach_script(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, str(args.node_path))
	if node == null:
		return _missing(root, str(args.node_path))
	var script_path := str(args.script_path)
	var created_file := not FileAccess.file_exists(script_path)
	var loaded: Variant = _load_or_create_script(script_path, node)
	if loaded is String:
		return McpTool.error(loaded)
	var script: Script = loaded
	var action := ACTION_PREFIX + "attach %s to %s" % [script_path.get_file(), node.name]
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_property(node, &"script", script)
	undo_redo.add_undo_property(node, &"script", node.get_script())
	undo_redo.commit_action()
	_record("attach_script", args, action, root)
	return _done("%s%s attached to %s." % [script_path, " (created)" if created_file else "", SceneAccess.relative_path(root, node)], action)


# --- internos ------------------------------------------------------------------------------------

## El script de `script_path` para `node` (lo crea con `extends <clase del nodo>` si no existe), o
## el motivo del error. Un .cs (m14-07) se crea como clase partial con el nombre del archivo.
func _load_or_create_script(script_path: String, node: Node) -> Variant:
	var check := ProtectedPaths.validate_res_write(script_path)
	if not check.error.is_empty():
		return check.error
	script_path = check.path
	var extension := script_path.get_extension()
	if not extension in ["gd", "cs"]:
		return "`script_path` must be res://…gd or res://…cs."
	if extension == "cs" and not ClassDB.class_exists(&"CSharpScript"):
		return "This editor has no C# support: C# scripts need the .NET version of Godot."
	if extension == "cs" and not script_path.get_file().get_basename().is_valid_identifier():
		return "A C# script's file name is its class name: %s is not a valid one (use PascalCase, like Player.cs)." % script_path.get_file()
	if not FileAccess.file_exists(script_path):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(script_path.get_base_dir()))
		var file := FileAccess.open(script_path, FileAccess.WRITE)
		if file == null:
			return "Could not create %s: %s." % [script_path, error_string(FileAccess.get_open_error())]
		file.store_string(script_template(extension, script_path.get_file().get_basename(), node.get_class()))
		file.close()
		EditorInterface.get_resource_filesystem().update_file(script_path)
	var script := ResourceLoader.load(script_path, "", ResourceLoader.CACHE_MODE_REPLACE) as Script
	if script == null:
		return "Could not load %s (does it have errors? try validate_scripts)." % script_path
	var base := script.get_instance_base_type()
	if not String(base).is_empty() and not node.is_class(base):
		return "%s extends %s and %s is %s: cannot attach it." % [script_path, base, node.name, node.get_class()]
	return script


## Lo que tiene un script nuevo: `extends` en GDScript; en C#, la clase partial con el nombre del archivo.
static func script_template(extension: String, class_name_of_file: String, base: String) -> String:
	if extension == "cs":
		return "using Godot;\n\npublic partial class %s : %s\n{\n\tpublic override void _Ready()\n\t{\n\t}\n}\n" % [class_name_of_file, base]
	return "extends %s\n\n\nfunc _ready() -> void:\n\tpass\n" % base


## La escena sobre la que se edita: la indicada en `scene` (se abre si hace falta) o la actual.
## Los botones de @export_tool_button de `object`: `{name, text}` (el texto es el que muestra el
## inspector: el de la anotación, o el nombre de la propiedad).
static func tool_buttons(object: Object) -> Array[Dictionary]:
	var buttons: Array[Dictionary] = []
	for property: Dictionary in object.get_property_list():
		if int(property.get("hint", 0)) == PROPERTY_HINT_TOOL_BUTTON:
			var text := str(property.get("hint_string", "")).get_slice(",", 0)
			buttons.append({"name": str(property.name), "text": text if not text.is_empty() else str(property.name).capitalize()})
	return buttons


func _press_tool_button(args: Dictionary) -> Dictionary:
	var root := _scene_root(args)
	if root == null:
		return _no_scene(args)
	var node := SceneAccess.find_node(root, McpTool.str_arg(args, "node_path"))
	if node == null:
		return _missing(root, McpTool.str_arg(args, "node_path"))
	var wanted := McpTool.str_arg(args, "button")
	var buttons := tool_buttons(node)
	var found: Dictionary = {}
	for button: Dictionary in buttons:
		if button.name == wanted or str(button.text).to_lower() == wanted.to_lower():
			found = button
			break
	if found.is_empty():
		var names: PackedStringArray = []
		for button: Dictionary in buttons:
			names.append("%s («%s»)" % [button.name, button.text])
		if names.is_empty():
			return McpTool.error("%s has no @export_tool_button buttons." % node.name)
		return McpTool.error("%s has no button '%s'. Its buttons: %s" % [node.name, wanted, UntrustedText.wrap(", ".join(names))])
	var callable: Variant = node.get(found.name)
	if not callable is Callable or not (callable as Callable).is_valid():
		return McpTool.error("The button %s of %s has nothing to call: its script must be @tool, and the editor must have reloaded it (a script with errors isn't)." % [found.name, node.name])
	# Con await: un botón común devuelve enseguida; uno con await (una corrutina) devuelve al terminar.
	# Sin await, GDScript no deja llamar una corrutina («async function without await»).
	var pressed_at := int(Time.get_unix_time_from_system())
	var result: Variant = await (callable as Callable).call()
	var text := "Pressed «%s» on %s (unix time %d)." % [found.text, node.name, pressed_at]
	if result != null:
		text += " It returned: %s" % UntrustedText.wrap(str(result).left(2000))
	# m11-84: un botón que arranca trabajo en segundo plano (un hilo, un proceso) vuelve enseguida.
	text += " If the button started work that finishes later, wait for it with editor_wait (`file` it writes with `after`: %d, or `output`), not a loop in the shell." % pressed_at
	return McpTool.text(text)


func _scene_root(args: Dictionary) -> Node:
	var scene := McpTool.str_arg(args, "scene")
	var root := EditorInterface.get_edited_scene_root()
	if scene.is_empty() or (root and root.scene_file_path == scene):
		return root
	if not ResourceLoader.exists(scene, "PackedScene"):
		return null
	EditorInterface.open_scene_from_path(scene)
	root = EditorInterface.get_edited_scene_root()
	return root if root and root.scene_file_path == scene else null


func _no_scene(args: Dictionary) -> Dictionary:
	var scene := McpTool.str_arg(args, "scene")
	if scene.is_empty():
		return McpTool.error("There is no open scene. Open one with open_scene or create it with create_scene.")
	return McpTool.error("Could not open %s." % scene)


func _missing(root: Node, node_path: String) -> Dictionary:
	var children: PackedStringArray = []
	for child: Node in SceneAccess.scene_children(root, root):
		children.append(String(child.name))
	return McpTool.error("There is no node '%s' in %s. Paths are relative to the root (\".\"); children of the root: %s. Use scene_tree." % [node_path, root.scene_file_path.get_file(), ", ".join(children)])


## Instancia una clase de Godot o un class_name del proyecto. Devuelve el Node o un mensaje.
static func _instantiate_type(type_name: String) -> Variant:
	if ClassDB.class_exists(type_name):
		if not ClassDB.is_parent_class(type_name, &"Node"):
			return "%s is not a Node." % type_name
		if not ClassDB.can_instantiate(type_name):
			return "%s is abstract: choose a subclass." % type_name
		return ClassDB.instantiate(type_name)
	for info: Dictionary in ProjectSettings.get_global_class_list():
		if info.get("class") == type_name:
			var instance: Variant = ValueCoercion.instantiate_script_class(str(info.path))
			if instance is String:
				return instance
			if not instance is Node:
				return "%s does not extend Node." % type_name
			return instance
	return "There is no class '%s' (neither as a Godot class nor as a project class_name)." % type_name


## `base`, o `base2`, `base3`… el primero que no usa ningún hijo de `parent`.
static func _free_name(parent: Node, base: String) -> String:
	var stem := base.trim_suffix(str(base.to_int())) if base.to_int() > 0 and base.ends_with(str(base.to_int())) else base
	var index := 2
	while parent.has_node(NodePath("%s%d" % [stem, index])):
		index += 1
	return "%s%d" % [stem, index]


## El nodo y sus descendientes que pertenecen a la escena (para restaurar owners).
static func _owned_subtree(root: Node, node: Node) -> Array[Node]:
	var result: Array[Node] = [node]
	for child: Node in node.find_children("*", "", true, false):
		if child.owner == root:
			result.append(child)
	return result


func _select(node: Node) -> void:
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(node)


func _record(tool_name: String, args: Dictionary, action: String, root: Node) -> void:
	if on_action.is_valid():
		on_action.call(tool_name, args, EditorUndo.record(action, root))


static func _done(text: String, action: String) -> Dictionary:
	return McpTool.text("%s\nUndo step: «%s»." % [text, action])
