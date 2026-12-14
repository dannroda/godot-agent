@tool
extends RefCounted
## Ícono de ForgeAgent (el logo de 16 px, sin el fondo del tile) para la main screen
## y el dock, a la escala del editor. Va como texto y se rasteriza acá: un .svg dentro del addon
## tendría que importarse antes de que el plugin lo pueda cargar.

const AgentTheme := preload("agent_theme.gd")

## 16×16. El contorno del globo toma el color de texto del editor, para que se lea en temas claros.
const SVG := AgentTheme.LOGO_GLYPH_SVG

static var _texture: Texture2D


## null si no se pudo rasterizar.
static func texture() -> Texture2D:
	if _texture == null:
		var image := Image.new()
		var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
		var svg := SVG
		if Engine.is_editor_hint():
			var text := EditorInterface.get_editor_theme().get_color(&"font_color", &"Editor")
			svg = svg.replace(AgentTheme.LOGO_STEEL, "#" + text.to_html(false))
		if image.load_svg_from_string(svg, scale) == OK:
			_texture = ImageTexture.create_from_image(image)
	return _texture
