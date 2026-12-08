@tool
extends RefCounted
## La vista previa de un modelo 3D: lo que comparten godot.preview_model (AnvilMcp) y la tarjeta 3D del
## chat (ForgeAgent). Solo estáticos.

const CameraViews := preload("../playtest/runtime/camera_views.gd")

## Tamaño de cada vista de preview_model.
const PREVIEW_SIZE := Vector2i(640, 480)
const PREVIEW_DEFAULT_ANGLES := 4
## Distancia al centro en radios del modelo (con fov 50°, el modelo entero entra con margen).
const PREVIEW_RADII := 2.6
const PREVIEW_BACKGROUND := Color(0.32, 0.33, 0.36)


## Revisa lo pedido a preview_model sin dibujar: {path, resource, angles, distance (-1 = la que
## entre)} o {error}. Una escena con scripts no: instanciarla en el editor correría sus @tool.
static func plan_preview(args: Dictionary) -> Dictionary:
	var path := str(args.get("path", "")).strip_edges()
	if not path.begins_with("res://"):
		return {"error": "`path` must be a res:// path of a model in the project."}
	if not ResourceLoader.exists(path):
		return {"error": "%s does not exist or has not been imported yet (wait with editor_wait idle: true)." % path}
	var angles := int(args.get("angles", PREVIEW_DEFAULT_ANGLES))
	if angles < 1 or angles > CameraViews.MAX_ANGLES:
		return {"error": "angles goes from 1 to %d." % CameraViews.MAX_ANGLES}
	var distance := float(args.get("distance", -1.0))
	if args.has("distance") and not (distance > 0.0 and is_finite(distance)):
		return {"error": "distance must be a positive number."}
	var resource := ResourceLoader.load(path)
	if resource is PackedScene:
		var state := (resource as PackedScene).get_state()
		for node in state.get_node_count():
			for property in state.get_node_property_count(node):
				if state.get_node_property_name(node, property) == &"script" and state.get_node_property_value(node, property) != null:
					return {"error": "%s has scripts (node %s): preview_model only shows models. To see a scene, open it and use capture_editor_viewport with angles." % [path, state.get_node_path(node)]}
	elif not resource is Mesh:
		return {"error": "%s is a %s, not a 3D model (a scene or a Mesh)." % [path, resource.get_class() if resource else "file Godot can't load"]}
	return {"path": path, "resource": resource, "angles": angles, "distance": distance}


## Las vistas en órbita alrededor de `box`, para CameraViews.render. `distance` < 0: la que entra.
static func preview_views(box: AABB, angles: int, distance: float) -> Dictionary:
	var center := box.get_center()
	var radius := maxf(box.size.length() / 2.0, 0.001)
	var orbit := distance if distance > 0.0 else radius * PREVIEW_RADII
	var views: Array[Dictionary] = []
	for i in angles:
		var heading := 360.0 * i / angles
		views.append({"label": "angle %d of %d: heading %d°, %d° up, %.2f m from the center" % [i + 1, angles, roundi(heading), roundi(CameraViews.ELEVATION_DEG), orbit],
			"transform": CameraViews.orbit(center, heading, CameraViews.ELEVATION_DEG, orbit)})
	return {"views": views, "three_d": true, "near": maxf(orbit / 1000.0, 0.001), "far": orbit + radius * 4.0}


## El mundo propio de la vista previa: fondo gris, luz ambiente pareja, una luz principal y una de
## relleno. No se dibuja por su cuenta: CameraViews renderiza con cámaras en otro SubViewport que
## comparte este mundo. La tarjeta 3D del chat (m11-89) usa el mismo con su propia cámara.
static func stage() -> SubViewport:
	var stage := SubViewport.new()
	stage.name = "PreviewModelStage"
	stage.own_world_3d = true
	stage.size = PREVIEW_SIZE
	stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = PREVIEW_BACKGROUND
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.75, 0.75, 0.78)
	environment.ambient_light_energy = 0.3
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world := WorldEnvironment.new()
	world.environment = environment
	stage.add_child(world)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	key.light_energy = 0.8
	stage.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-20.0, 145.0, 0.0)
	fill.light_energy = 0.25
	stage.add_child(fill)
	return stage


## El nodo que se muestra de un recurso que pasó plan_preview: la escena instanciada o un
## MeshInstance3D con el Mesh. null si la raíz de la escena no es 3D.
static func model_node(resource: Resource) -> Node3D:
	if resource is PackedScene:
		var instance := (resource as PackedScene).instantiate()
		if instance is Node3D:
			return instance
		if instance:
			instance.free()
		return null
	if resource is Mesh:
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.mesh = resource
		return mesh_instance
	return null


## La caja de las mallas visibles del modelo, ya en el árbol (en coordenadas del mundo propio).
static func model_box(model: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var visuals: Array = model.find_children("*", "VisualInstance3D", true, false)
	if model is VisualInstance3D:
		visuals.append(model)
	for node: Node in visuals:
		var visual := node as VisualInstance3D
		if not visual.is_visible_in_tree() or visual is Light3D:
			continue
		var global_box := visual.global_transform * visual.get_aabb()
		box = global_box if first else box.merge(global_box)
		first = false
	return box
