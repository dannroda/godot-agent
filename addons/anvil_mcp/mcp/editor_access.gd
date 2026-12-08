@tool
extends RefCounted
## Acceso al editor desde las tools del server. Es la copia del server de lo que el cliente tiene en
## ui/agent_theme.gd, ui/editor_context.gd y acp/fs_handler.gd: cada plugin se instala sin el otro.

const MAX_IMAGE_SIDE := 1280


## El EditorInterface, o null fuera del editor (tests, la app aparte).
static func editor() -> Object:
	return Engine.get_singleton(&"EditorInterface") if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface") else null


## La carpeta del proyecto, absoluta y sin la barra final (la misma clave que usa la app aparte).
static func project_path() -> String:
	return ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")


## Captura del viewport 2D o 3D del editor, achicada a MAX_IMAGE_SIDE, o null.
static func capture_viewport(three_d: bool) -> Image:
	var ei := editor()
	if ei == null:
		return null
	var viewport: SubViewport = ei.get_editor_viewport_3d(0) if three_d else ei.get_editor_viewport_2d()
	if viewport == null:
		return null
	var image := viewport.get_texture().get_image()
	if image == null or image.is_empty():
		return null
	return fit_image(image, MAX_IMAGE_SIDE)


static func fit_image(image: Image, max_side: int) -> Image:
	var longest := maxi(image.get_width(), image.get_height())
	if longest > max_side:
		var factor := float(max_side) / float(longest)
		image.resize(maxi(1, int(image.get_width() * factor)), maxi(1, int(image.get_height() * factor)), Image.INTERPOLATE_LANCZOS)
	return image


## El primer tramo de `path` que es un link a algo fuera de `roots`, o "" si no sale de ellos.
static func link_escape(path: String, roots: PackedStringArray) -> String:
	var base := ""
	for root: String in roots:
		if _inside(path, root):
			base = root
			break
	if base.is_empty():
		return ""
	var current := base
	for part: String in path.substr(base.length()).split("/", false):
		var next := current.path_join(part)
		var hops := 0
		while hops < 8:
			var dir := DirAccess.open(next.get_base_dir())
			if dir == null or not dir.is_link(next.get_file()):
				break
			var target := dir.read_link(next.get_file())
			next = (target if target.is_absolute_path() else next.get_base_dir().path_join(target)).simplify_path()
			hops += 1
		if hops > 0 and not Array(roots).any(func(root: String) -> bool: return _inside(next, root)):
			return current.path_join(part)
		current = next
	return ""


static func _inside(path: String, root: String) -> bool:
	return not root.is_empty() and (path == root or path.begins_with(root + "/"))
