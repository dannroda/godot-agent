@tool
extends RefCounted
## Validadores de solo lectura (m14-04): física (cuerpos sin forma, formas sueltas, capas y máscaras
## que no se cruzan), TileMapLayers (sin TileSet, celdas que el TileSet no tiene, tiles sin colisión) y
## la estructura de escenas (m14-09). El agente los corre después de tocar algo para verificarse.

const McpTool := preload("res://addons/forge_anvil_common/mcp/mcp_tool.gd")
const UntrustedText := preload("res://addons/forge_anvil_common/mcp/untrusted_text.gd")
const ToolGroups := preload("res://addons/forge_anvil_common/mcp/tool_groups.gd")
const SceneAccess := preload("scene_access.gd")
const EditorAccess := preload("../editor_access.gd")

const SCENE_ARG := {"type": "string", "description": "res://…tscn path (default: the open scene)"}
const NODE_ARG := {"type": "string", "description": "Only this node and what is under it (NodePath from the scene root; default: the whole scene)"}
## Celdas inválidas que se nombran; las demás se cuentan.
const CELLS_SHOWN := 8
## Nodos que se nombran en un hallazgo repetido; los demás se cuentan.
const NODES_SHOWN := 5
const SCENES_MAX := 20
## Escenas que se recorren buscando ciclos de instancias.
const CYCLE_SCENES_MAX := 500


func tools() -> Array:
	var group := ToolGroups.GROUP_DIAGNOSTICS
	return [
		McpTool.enveloped(McpTool.create("validate_physics", group,
			"Checks the physics setup of a scene: bodies and areas without a collision shape, shapes with no shape resource or outside a body, and collision layers and masks that match nothing in the scene. Run it after adding or changing physics.",
			{"scene": SCENE_ARG, "node_path": NODE_ARG}, [], _validate_physics), McpTool.ENVELOPE_PARTS),
		McpTool.enveloped(McpTool.create("validate_tilemap", group,
			"Checks the TileMapLayers of a scene: missing TileSet, cells whose source or atlas tile the TileSet doesn't have, and placed tiles without collision when the TileSet has physics layers. Run it after painting or changing a map.",
			{"scene": SCENE_ARG, "node_path": NODE_ARG}, [], _validate_tilemap), McpTool.ENVELOPE_PARTS),
		McpTool.enveloped(McpTool.create("validate_scene", group,
			"Checks the structure of scenes without running them: stored NodePath properties that resolve to no node (an error for exported script variables, which break get_node() at runtime; a warning for built-in ones), scripts and resources that are missing on disk, siblings with the same name, scenes that instance each other in a cycle, and empty exported references (a note: they may be assigned at runtime). Repeated findings are grouped. It doesn't run the scene: run_scene does a short real start.",
			{"scene": SCENE_ARG, "scenes": {"type": "array", "items": {"type": "string"}, "description": "Several res://…tscn paths at once (at most %d)" % SCENES_MAX}}, [], _validate_scene), McpTool.ENVELOPE_PARTS),
	]


func _validate_physics(args: Dictionary) -> Dictionary:
	return _run(args, physics_issues, "physics")


func _validate_tilemap(args: Dictionary) -> Dictionary:
	return _run(args, tilemap_issues, "TileMapLayer")


func _run(args: Dictionary, check: Callable, what: String) -> Dictionary:
	var resolved := SceneAccess.resolve(McpTool.str_arg(args, "scene"))
	if not resolved.error.is_empty():
		return McpTool.error(resolved.error)
	var node_path := McpTool.str_arg(args, "node_path")
	var start: Node = SceneAccess.find_node(resolved.root, node_path) if not node_path.is_empty() else resolved.root
	if start == null:
		resolved.release()
		return McpTool.error("No node at '%s' in %s." % [node_path, resolved.path])
	var report: Dictionary = check.call(start)
	resolved.release()
	var issues: PackedStringArray = report.issues
	var header := "%s · %s" % [resolved.path if not resolved.path.is_empty() else "(unsaved scene)", report.summary]
	if issues.is_empty():
		return McpTool.text("%s · no %s problems found." % [header, what])
	# Cada problema nombra nodos de la escena: la lista va en un sobre (m11-45).
	return McpTool.text("%s · %d problem%s:\n%s" % [header, issues.size(), "" if issues.size() == 1 else "s", UntrustedText.wrap("- " + "\n- ".join(issues))])


# --- física ------------------------------------------------------------------------------------------

## `{issues: PackedStringArray, summary: String}` de los cuerpos, áreas y formas bajo `root`.
static func physics_issues(root: Node) -> Dictionary:
	var issues: PackedStringArray = []
	var objects: Array[Node] = []
	var shape_count := 0
	var tile_layers: Array[int] = []
	for node: Node in _all(root):
		if node is CollisionObject2D or node is CollisionObject3D:
			objects.append(node)
			if _shapes_of(node) == 0:
				issues.append("%s (%s) has no enabled CollisionShape or CollisionPolygon child with a shape: it collides with nothing." % [_path(root, node), node.get_class()])
		elif _is_shape_node(node):
			shape_count += 1
			if not (node.get_parent() is CollisionObject2D or node.get_parent() is CollisionObject3D):
				issues.append("%s is not a direct child of a body or area: it does nothing." % _path(root, node))
			elif not _has_shape(node):
				issues.append("%s has no shape (empty `shape` or `polygon`)." % _path(root, node))
		elif node is TileMapLayer and (node as TileMapLayer).tile_set and (node as TileMapLayer).collision_enabled:
			var tile_set := (node as TileMapLayer).tile_set
			for i in tile_set.get_physics_layers_count():
				tile_layers.append(tile_set.get_physics_layer_collision_layer(i))
	for object: Node in objects:
		var layer := int(object.get(&"collision_layer"))
		var mask := int(object.get(&"collision_mask"))
		var is_area := object is Area2D or object is Area3D
		if mask == 0 and (not is_area or bool(object.get(&"monitoring"))):
			issues.append("%s has collision_mask 0: %s." % [_path(root, object), "it detects nothing" if is_area else "it doesn't collide with anything (it falls or passes through everything)"])
		elif mask != 0 and objects.size() + tile_layers.size() > 1 and not _mask_matches(object, mask, objects, tile_layers):
			issues.append("%s's collision_mask (%s) matches no collision_layer in this scene: nothing here can touch it (fine if what it hits is spawned at runtime)." % [_path(root, object), _bits(mask)])
		if layer == 0 and not is_area:
			issues.append("%s has collision_layer 0: no other body or area can detect it." % _path(root, object))
	var summary := "%d bodies/areas, %d shapes" % [objects.size(), shape_count]
	return {"issues": issues, "summary": summary}


static func _shapes_of(object: Node) -> int:
	var count := 0
	for child: Node in object.get_children():
		if _is_shape_node(child) and _has_shape(child) and not bool(child.get(&"disabled")):
			count += 1
	return count


static func _is_shape_node(node: Node) -> bool:
	return node is CollisionShape2D or node is CollisionPolygon2D or node is CollisionShape3D or node is CollisionPolygon3D


static func _has_shape(node: Node) -> bool:
	if node is CollisionShape2D or node is CollisionShape3D:
		return node.get(&"shape") != null
	return not (node.get(&"polygon") as PackedVector2Array).is_empty()


static func _mask_matches(object: Node, mask: int, objects: Array[Node], tile_layers: Array[int]) -> bool:
	for other: Node in objects:
		if other != object and int(other.get(&"collision_layer")) & mask:
			return true
	return tile_layers.any(func(layer: int) -> bool: return layer & mask)


static func _bits(value: int) -> String:
	var bits: PackedStringArray = []
	for i in 32:
		if value & (1 << i):
			bits.append(str(i + 1))
	return "layer%s %s" % ["s" if bits.size() > 1 else "", ", ".join(bits)]


# --- TileMapLayer --------------------------------------------------------------------------------------

## `{issues: PackedStringArray, summary: String}` de los TileMapLayers bajo `root` (incluido él).
static func tilemap_issues(root: Node) -> Dictionary:
	var issues: PackedStringArray = []
	var layers := 0
	var cells := 0
	for node: Node in _all(root):
		if not node is TileMapLayer:
			continue
		var layer := node as TileMapLayer
		layers += 1
		var used := layer.get_used_cells()
		cells += used.size()
		var name := _path(root, layer)
		if layer.tile_set == null:
			if not used.is_empty():
				issues.append("%s has %d cells but no TileSet: nothing is drawn." % [name, used.size()])
			else:
				issues.append("%s has no TileSet." % name)
			continue
		var tile_set := layer.tile_set
		var invalid: PackedStringArray = []
		var invalid_count := 0
		var with_collision := 0
		for coords: Vector2i in used:
			var source_id := layer.get_cell_source_id(coords)
			var atlas_coords := layer.get_cell_atlas_coords(coords)
			var source := tile_set.get_source(source_id) if tile_set.has_source(source_id) else null
			var atlas := source as TileSetAtlasSource
			if source == null or (atlas and not atlas.has_tile(atlas_coords)):
				invalid_count += 1
				if invalid.size() < CELLS_SHOWN:
					invalid.append("(%d, %d)" % [coords.x, coords.y])
				continue
			if atlas and tile_set.get_physics_layers_count() > 0:
				var data := layer.get_cell_tile_data(coords)
				if data and _tile_has_collision(data, tile_set.get_physics_layers_count()):
					with_collision += 1
		if invalid_count > 0:
			issues.append("%s: %d cells use a source or atlas tile its TileSet doesn't have (they draw nothing): %s%s." % [name, invalid_count, ", ".join(invalid), "…" if invalid_count > invalid.size() else ""])
		if tile_set.get_physics_layers_count() > 0:
			if not layer.collision_enabled:
				issues.append("%s has collision_enabled off although its TileSet has physics layers: its tiles don't collide." % name)
			elif with_collision == 0 and used.size() > invalid_count:
				issues.append("%s: none of its placed tiles has a collision polygon although the TileSet has physics layers (tileset_add_atlas with collision=true adds them)." % name)
	return {"issues": issues, "summary": "%d TileMapLayer%s, %d cells" % [layers, "" if layers == 1 else "s", cells]}


static func _tile_has_collision(data: TileData, physics_layers: int) -> bool:
	for i in physics_layers:
		if data.get_collision_polygons_count(i) > 0:
			return true
	return false


# --- escenas ------------------------------------------------------------------------------------------

func _validate_scene(args: Dictionary) -> Dictionary:
	var scenes: Array = args.get("scenes", []) if args.get("scenes") is Array else []
	if scenes.is_empty():
		scenes = [McpTool.str_arg(args, "scene")]
	if scenes.size() > SCENES_MAX:
		return McpTool.error("At most %d scenes per call (got %d)." % [SCENES_MAX, scenes.size()])
	var parts: PackedStringArray = []
	for scene: Variant in scenes:
		var report := scene_report(str(scene))
		if report.has("error") and scenes.size() == 1:
			return McpTool.error(report.error)
		parts.append(report.get("text", "%s · %s" % [scene, report.get("error", "")]))
	return McpTool.text("\n\n".join(parts))


## `{text}` con el informe de una escena, o `{error}` si no hay nada que revisar.
static func scene_report(scene: String) -> Dictionary:
	var findings := Findings.new()
	var path := scene
	if scene.is_empty():  # la abierta: lo del archivo se mira en el que tiene guardado
		var edited: Node = EditorAccess.editor().get_edited_scene_root()
		path = edited.scene_file_path if edited else ""
	var on_disk := path.begins_with("res://") and FileAccess.file_exists(path)
	if on_disk:
		disk_issues(path, findings)
	var cyclic := findings.has_kind("cycle")
	var resolved: SceneAccess.ResolvedNode = null
	if not cyclic:
		resolved = SceneAccess.resolve(scene)
		if not resolved.error.is_empty():
			if not on_disk:
				return {"error": resolved.error}
			findings.add("error", "load", "The scene could not be loaded or instantiated, so its nodes were not checked (see the missing files above, or get_errors).", "")
		else:
			path = resolved.path
			tree_issues(resolved.root, findings)
			resolved.release()
	var header := "%s · %s" % [path if not path.is_empty() else "(unsaved scene)", findings.summary()]
	if findings.is_empty():
		return {"text": header + " · no structural problems found."}
	return {"text": "%s:\n%s" % [header, UntrustedText.wrap(findings.render())]}


## Lo que se ve en el archivo y no en el árbol instanciado: recursos que faltan, hermanos con el mismo
## nombre (al instanciar, Godot los renombra en silencio) y ciclos de instancias.
static func disk_issues(scene: String, findings: Findings) -> void:
	for dependency: String in ResourceLoader.get_dependencies(scene):
		var dep_path := dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		if not _dependency_exists(dependency, dep_path):
			var is_script := dep_path.get_extension() in ["gd", "cs"]
			findings.add("error", "missing", ("Missing script %s" if is_script else "Missing resource %s") % dep_path, "")
	var seen := {}
	var regex := RegEx.create_from_string("^\\[node name=\"((?:[^\"\\\\]|\\\\.)*)\"(?:[^\\]]*?parent=\"((?:[^\"\\\\]|\\\\.)*)\")?")
	for line: String in FileAccess.get_file_as_string(scene).split("\n"):
		var found := regex.search(line)
		if found == null or found.get_string(2).is_empty():
			continue
		var key := found.get_string(2) + "/" + found.get_string(1)
		if seen.has(key):
			findings.add("error", "sibling", "Siblings with the same name (Godot renames the copy when it loads, so paths to it break)", key.trim_prefix("./"))
		seen[key] = true
	var cycle := instance_cycle(scene)
	if not cycle.is_empty():
		findings.add("error", "cycle", "Scenes instance each other in a cycle (the scene cannot load): " + " → ".join(cycle), "")


static func _dependency_exists(dependency: String, dep_path: String) -> bool:
	if FileAccess.file_exists(dep_path) or ResourceLoader.exists(dep_path):
		return true
	var uid := dependency.get_slice("::", 0)
	return uid.begins_with("uid://") and ResourceUID.has_id(ResourceUID.text_to_id(uid))


## El primer ciclo de escenas instanciadas que se alcanza desde `scene` (`[a, b, a]`), o vacío.
static func instance_cycle(scene: String) -> PackedStringArray:
	var stack: PackedStringArray = [scene]
	var done := {}
	return _cycle_from(scene, stack, done)


static func _cycle_from(scene: String, stack: PackedStringArray, done: Dictionary) -> PackedStringArray:
	if done.size() > CYCLE_SCENES_MAX:
		return PackedStringArray()
	for dependency: String in ResourceLoader.get_dependencies(scene):
		var child := dependency.get_slice("::", 2) if dependency.contains("::") else dependency
		if not child.get_extension() in ["tscn", "scn"] or done.has(child):
			continue
		if stack.has(child):
			var cycle := stack.slice(stack.find(child))
			cycle.append(child)
			return cycle
		stack.append(child)
		var found := _cycle_from(child, stack, done)
		if not found.is_empty():
			return found
		stack.remove_at(stack.size() - 1)
		done[child] = true
	return PackedStringArray()


## NodePaths guardados que no llevan a ningún nodo y referencias exportadas vacías, en los nodos de la
## escena (no en los de adentro de una escena instanciada: esos se revisan en la suya).
static func tree_issues(root: Node, findings: Findings) -> void:
	for node: Node in _all(root):
		if node != root and node.owner != root:
			continue
		var depth := 0 if node == root else root.get_path_to(node).get_name_count()
		for property: Dictionary in node.get_property_list():
			if property.usage & PROPERTY_USAGE_STORAGE:
				_property_issues(node, _path(root, node), depth, property, findings)


## Un camino que sube más arriba de la raíz depende de dónde se instancie la escena: no se juzga
## (el `skeleton` = ".." de un MeshInstance3D raíz, el `root_node` de un AnimationPlayer raíz).
static func _leaves_scene(depth: int, target: NodePath) -> bool:
	if target.is_absolute():
		return true
	var ups := 0
	while ups < target.get_name_count() and target.get_name(ups) == &"..":
		ups += 1
	return ups > depth


static func _property_issues(node: Node, name: String, depth: int, property: Dictionary, findings: Findings) -> void:
	var exported: bool = property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE != 0
	var value: Variant = node.get(property.name)
	if exported and property.usage & PROPERTY_USAGE_EDITOR and property.type == TYPE_OBJECT and value == null:
		findings.add("note", "empty:" + property.name, "Exported `%s` is empty (fine if the script assigns it at runtime)" % property.name, name)
	for target: NodePath in _node_paths(value):
		if not target.is_empty() and not _leaves_scene(depth, target) and node.get_node_or_null(target) == null:
			findings.add("error" if exported else "warning", "path:" + property.name,
				"%s `%s` = \"%s\" points to no node%s" % ["Exported" if exported else "Property", property.name, target, " (get_node() fails at runtime)" if exported else ""], name)


static func _node_paths(value: Variant) -> Array:
	if value is NodePath:
		return [value]
	if value is Array:
		return (value as Array).filter(func(item: Variant) -> bool: return item is NodePath)
	return []


## Hallazgos agrupados: el mismo problema en muchos nodos es una línea con los primeros nombres.
class Findings:
	extends RefCounted
	const ORDER: PackedStringArray = ["error", "warning", "note"]
	var _groups := {}

	func add(severity: String, kind: String, message: String, node: String) -> void:
		var key := "%s|%s|%s" % [severity, kind, message]
		if not _groups.has(key):
			_groups[key] = {"severity": severity, "kind": kind, "message": message, "nodes": PackedStringArray()}
		if not node.is_empty():
			var nodes: PackedStringArray = _groups[key].nodes
			nodes.append(node)
			_groups[key].nodes = nodes  # PackedStringArray se copia: hay que devolverlo

	func has_kind(kind: String) -> bool:
		return _groups.values().any(func(group: Dictionary) -> bool: return group.kind == kind)

	func is_empty() -> bool:
		return _groups.is_empty()

	func count(severity: String) -> int:
		return _groups.values().filter(func(group: Dictionary) -> bool: return group.severity == severity).size()

	func summary() -> String:
		return "%d error%s, %d warning%s, %d note%s" % [count("error"), "" if count("error") == 1 else "s", count("warning"), "" if count("warning") == 1 else "s", count("note"), "" if count("note") == 1 else "s"]

	func render() -> String:
		var lines: PackedStringArray = []
		for severity: String in ORDER:
			for group: Dictionary in _groups.values():
				if group.severity == severity:
					lines.append("- %s: %s%s" % [severity, group.message, _nodes_text(group.nodes)])
		return "\n".join(lines)

	static func _nodes_text(nodes: PackedStringArray) -> String:
		if nodes.is_empty():
			return ""
		var shown := nodes.slice(0, NODES_SHOWN)
		var more := nodes.size() - shown.size()
		return " (in %s%s)" % [", ".join(shown), " and %d more" % more if more > 0 else ""]


# --- utilidades ----------------------------------------------------------------------------------------

## `root` y todo lo que tiene debajo, también lo de las escenas instanciadas (sus formas cuentan).
static func _all(root: Node) -> Array[Node]:
	var result: Array[Node] = [root]
	for node: Node in root.find_children("*", "", true, false):
		result.append(node)
	return result


static func _path(root: Node, node: Node) -> String:
	return "." if node == root else str(root.get_path_to(node))
