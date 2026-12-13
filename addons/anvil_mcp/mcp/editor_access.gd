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
