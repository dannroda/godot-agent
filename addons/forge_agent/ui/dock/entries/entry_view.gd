@tool
extends VBoxContainer
## Base de las vistas de entradas del dock. Cada vista muestra una ChatEntry y se refresca cuando
## el SessionModel avisa que cambió. Las acciones del usuario salen por `action_requested`.

## `action` es un id ("retry", "show_log", "open_location"…); `payload` depende de la acción.
signal action_requested(action: String, payload: Variant)

const ChatEntry := preload("../../../session/chat_entry.gd")
const AgentTheme := preload("../../agent_theme.gd")
const MarkdownBBCode := preload("../../markdown/markdown_bbcode.gd")
const I18n := preload("res://addons/anvil_mcp/common/core/i18n.gd")

var entry: ChatEntry
var accent: Color = AgentTheme.CHANNEL_COLORS[&"perm"]
var markdown: MarkdownBBCode


func setup(chat_entry: ChatEntry, accent_color: Color, converter: MarkdownBBCode) -> void:
	entry = chat_entry
	accent = accent_color
	markdown = converter


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", AgentTheme.px(4))
	_build()
	refresh()


## Arma los nodos (una vez).
func _build() -> void:
	pass


## Vuelve a leer `entry`. Puede llamarse muchas veces seguidas (streaming).
func refresh() -> void:
	pass


## La hora en que se mandó el mensaje, chica y atenuada. Vacía si no se sabe (historial de antes).
func make_time_label(align: HorizontalAlignment) -> Label:
	var label := Label.new()
	label.name = "SentAt"
	label.horizontal_alignment = align
	label.add_theme_color_override(&"font_color", AgentTheme.MUTED)
	label.add_theme_font_size_override(&"font_size", AgentTheme.px(10))
	label.text = clock_text(entry.created_unix, Time.get_unix_time_from_system())
	label.visible = not label.text.is_empty()
	label.tooltip_text = Time.get_datetime_string_from_unix_time(int(entry.created_unix + _bias()), true) if label.visible else ""
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	return label


## «14:05» si es de hoy; si no, con la fecha: «03/12 14:05». En la hora local.
static func clock_text(unix: float, now: float, bias_seconds: int = _bias()) -> String:
	if unix <= 0.0:
		return ""
	var at := Time.get_datetime_dict_from_unix_time(int(unix) + bias_seconds)
	var today := Time.get_datetime_dict_from_unix_time(int(now) + bias_seconds)
	var clock := "%02d:%02d" % [at.hour, at.minute]
	if at.year == today.year and at.month == today.month and at.day == today.day:
		return clock
	return "%02d/%02d %s" % [at.day, at.month, clock]


static func _bias() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


static func make_rich_label(selectable: bool = true) -> RichTextLabel:
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.selection_enabled = selectable
	label.context_menu_enabled = selectable
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_override(&"mono_font", AgentTheme.mono_font())
	return label
