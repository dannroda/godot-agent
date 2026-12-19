@tool
extends AcceptDialog
## Visor de solo lectura de un markdown (el plan, un .md que el Script Editor no puede abrir porque
## está fuera del proyecto): renderizado, con scroll y texto seleccionable. Se libera al cerrarse.
## Uso: `MarkdownViewer.open(texto, "Título", self)`; devuelve el visor para sumarle botones.

const AgentTheme := preload("../agent_theme.gd")
const I18n := preload("res://addons/anvil_mcp/common/core/i18n.gd")
const EditorWindows := preload("../editor_windows.gd")
const MarkdownBBCode := preload("markdown_bbcode.gd")

var _text: RichTextLabel


static func open(markdown: String, title_text: String, near: Node) -> AcceptDialog:
	var viewer: AcceptDialog = new()
	viewer.title = title_text
	viewer._text.text = MarkdownBBCode.new().convert(markdown)
	var host: Node = AgentTheme.editor().get_base_control() if AgentTheme.has_editor() else near.get_tree().root
	host.add_child(viewer)
	viewer.popup_centered_ratio(0.75)
	return viewer


## Un .md de disco; false si no se pudo leer.
static func open_file(path: String, near: Node) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	open(file.get_as_text(), path.get_file(), near)
	return true


func _init() -> void:
	exclusive = false
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ok_button_text = I18n.t("Close")
	visibility_changed.connect(func() -> void:
		if not visible:
			EditorWindows.free_later(self))
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.selection_enabled = true
	_text.context_menu_enabled = true
	_text.add_theme_font_override(&"mono_font", AgentTheme.mono_font())
	_text.meta_clicked.connect(func(meta: Variant) -> void: OS.shell_open(str(meta)))
	add_child(_text)
