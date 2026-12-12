@tool
extends RefCounted
## A dónde lleva el click en un chip de contexto: la escena, la selección, el archivo o el script.

const AgentTheme := preload("../agent_theme.gd")

const NOT_EDITABLE := ["png", "jpg", "jpeg", "webp", "svg", "glb", "gltf", "wav", "ogg", "mp3"]


## Una escena se abre en su pestaña; un script o un recurso, en su editor; lo demás se marca en el
## FileSystem. Fuera del proyecto (o en la app), en el gestor de archivos.
static func open_path(path: String) -> void:
	var editor := AgentTheme.editor()
	if not path.begins_with("res://") or editor == null:
		OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))
		return
	if path.get_extension() in ["tscn", "scn"]:
		editor.open_scene_from_path(path)
		editor.set_main_screen_editor("3D" if editor.get_edited_scene_root() is Node3D else "2D")
	elif ResourceLoader.exists(path) and path.get_extension() not in NOT_EDITABLE:
		editor.edit_resource(load(path))
	else:
		editor.get_file_system_dock().navigate_to_path(path)


## La selección del editor, en el inspector y en su pantalla (2D o 3D).
static func show_selection() -> void:
	var editor := AgentTheme.editor()
	var nodes: Array = editor.get_selection().get_selected_nodes() if editor else []
	if not nodes.is_empty():
		editor.set_main_screen_editor("3D" if nodes[0] is Node3D else "2D")
		editor.edit_node(nodes[0])


static func open_script(path: String, line: int) -> void:
	if AgentTheme.editor() and ResourceLoader.exists(path):
		AgentTheme.editor().edit_script(load(path), line)


## La miniatura del chip: la imagen a la altura del texto, para reconocerla sin abrirla.
static func thumbnail(image: Image) -> Texture2D:
	var thumb := image.duplicate() as Image
	var scale := minf(AgentTheme.px(18) / float(maxi(1, thumb.get_height())), AgentTheme.px(40) / float(maxi(1, thumb.get_width())))
	thumb.resize(maxi(1, roundi(thumb.get_width() * scale)), maxi(1, roundi(thumb.get_height() * scale)), Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(thumb)
