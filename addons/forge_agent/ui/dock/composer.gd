@tool
extends VBoxContainer
## Composer del dock: chips de contexto, texto con autocompletado (`/` comandos del agente,
## `@` archivos y nodos), medidor de contexto, selectores de modo y de modelo y enviar/detener.
## Enter envía (con un turno en curso, el dock lo deja en cola), Ctrl+Enter envía y sigue al agente
## (m11-67), Shift+Enter baja de línea y Esc cancela el turno. Flecha arriba en la primera línea y abajo en la última recorren los
## prompts enviados, como en una terminal. Ctrl+V con una imagen (o archivos copiados) en el
## portapapeles la adjunta en lugar de pegar texto; los archivos arrastrados desde el FileSystem
## también se adjuntan.

signal submitted(text: String)
## Ctrl+Enter (m11-67): justo antes de `submitted`, el dock prende «Seguir al agente» para ese pedido.
signal follow_requested
signal cancel_requested
signal model_selected(value: String)
## Un HarnessMode elegido en el selector de modo.
signal mode_selected(mode: int)
signal screenshot_requested
signal context_chip_removed(chip_id: String)
## Click en el chip (no en su ✕): llevar a lo que nombra, o ver la imagen.
signal context_chip_pressed(chip_id: String)
signal image_pasted(image: Image)
## Rutas absolutas o res:// pegadas o arrastradas.
signal files_attached(paths: PackedStringArray)
## «Planificar» (m11-58): el dock pide el plan con lo que haya escrito.
signal plan_requested
## «+ → Receta…» (m11-30): el dock abre la lista de recetas.
signal recipe_requested
## Clic en el porcentaje del contexto cuando está alto (m11-35): seguir en una sesión nueva con resumen.
signal handoff_requested

const AgentTheme := preload("../agent_theme.gd")
const HoverTooltip := preload("../hover_tooltip.gd")
const SuggestionList := preload("suggestion_list.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const AtomicFile := preload("../../core/atomic_file.gd")

const PLACEHOLDER := "Ask for something… @ for nodes and files, / for commands"  # i18n
const PLACEHOLDER_BUSY := "The agent is working: Enter queues the message"  # i18n
const PLACEHOLDER_ONESHOT := "One-shot running: write to the agent; it gets it when the turn ends"  # i18n
const SCREENSHOT_TOOLTIP := "Attach a viewport screenshot (Ctrl+V pastes an image)"  # i18n
## Prompts que se recuerdan (los más viejos se descartan).
const HISTORY_LIMIT := 100
## Filas que se cargan en la lista (se ven hasta SuggestionList.MAX_ROWS, el resto con scroll).
const LIST_LIMIT := 200
## Más líneas que esto en el portapapeles no es una lista de archivos copiados.
const PASTED_FILES_LIMIT := 20
## Alto del texto (m17-22): crece con lo escrito entre el mínimo y AUTO_MAX_RATIO del dock; con la
## manija se fija a mano hasta MANUAL_MAX_RATIO. El alto fijado vale para todas las pestañas.
const MIN_INPUT_HEIGHT := 72.0
const AUTO_MAX_RATIO := 0.4
const MANUAL_MAX_RATIO := 0.7
const SETTING_HEIGHT := "godot_agent/ui/composer_height"
const GROUP := &"godot_agent_composers"
## Alto fijado con la manija, sin la escala del editor (0 = sigue al texto, -1 = sin leer).
static var _manual_height: float = -1.0

## Callable() -> Array[Dictionary] `{label, insert}` para `@`.
var mention_provider: Callable
## Archivo JSON con los prompts enviados ("" = solo en memoria). Lo fija el dock antes de agregarlo.
var history_path: String = ""

var _accent: Color
var _chips: HFlowContainer
var _suggestions: SuggestionList
## Opciones de `@` mientras la lista está abierta (se piden una vez al abrirla).
var _mention_cache: Array = []
## Columna de la palabra donde se cerró la lista con Esc: no se vuelve a abrir mientras siga.
var _dismissed_at: int = -1
## Prompts enviados, del más viejo al más nuevo.
var _history: PackedStringArray = []
## Posición al recorrer el historial (-1 = editando el borrador) y el borrador guardado.
var _history_index: int = -1
var _draft: String = ""
var _recalling: bool = false
var _input: CodeEdit
var _meter: Label
## «+» (m12-18): mencionar un nodo o archivo, adjuntar una captura y los comandos del agente, en un
## menú en vez de tres íconos sueltos.
var _add_menu: MenuButton
const ADD_MENTION := 0
const ADD_IMAGE := 1
const ADD_COMMAND := 2
const ADD_PLAN := 3
const ADD_RECIPE := 4
const RECIPE_COMMAND := "/recipe"
const PLAN_TOOLTIP := "Plan before building: the agent writes a plan that you approve, edit or send back (/plan). What you wrote here is what it plans."  # i18n
## Los comandos que resuelve el harness (no van al agente): primeros en el menú de /.
## `plan`: solo si se puede planificar con el agente de la sesión.
const HARNESS_COMMANDS: Array[Dictionary] = [
	{"name": "plan", "needs": "plan", "description": "Ask for a plan to approve before building (harness)"},  # i18n
	{"name": "handoff", "needs": "handoff", "description": "Continue in a new session with a summary of this one; optionally, what to do there (harness)"},  # i18n
	{"name": "remember", "needs": "remember", "description": "Save a fact about the project in the agent's instructions file (harness; also /recordar)"},  # i18n
	{"name": "second-opinion", "needs": "second_opinion", "description": "Ask another agent for a read-only opinion on your question and the last turn's changes (harness)"},  # i18n
	{"name": "recipe", "needs": "recipe", "description": "Fill in a recipe of the project: a reusable request with parameters and checks (harness)"},  # i18n
]
var _plan_button: Button
var _plan_available: bool = false
## /handoff en el menú de /: hay una sesión de la que seguir (m11-35).
var handoff_available: bool = false
## /remember en el menú de / (m11-36): lo prende el dock.
var remember_available: bool = false
## /second-opinion en el menú de / (m11-28): con una sesión abierta (el oráculo mira su proyecto).
var second_opinion_available: bool = false
## /recipe en el menú de / (m11-30): los nombres (slug) de las recetas que se pueden lanzar, para
## autocompletar `/recipe <nombre>`. Vacío: no hay recetas y /recipe no se ofrece.
var recipe_names: PackedStringArray = []
## Desde este uso del contexto, el porcentaje de la fila se pinta de advertencia.
const METER_SHOW_RATIO := 0.8
var _mode_button: OptionButton
## Los modos `pinned` como botones a la vista y «⋯» con los demás (m21-02). Es una vista del
## desplegable, que sigue siendo el que manda; con poco ancho (nivel 1 o más) vuelve el desplegable.
var _mode_strip: PanelContainer
var _mode_segments: HBoxContainer
var _mode_more: MenuButton
var _mode_hint: Label
var _modes: Array[Dictionary] = []
var _current_mode: int = -1
var _model_button: OptionButton
var _send_button: Button
var _screenshot_button: Button
## () -> bool: hay un turno en curso (el botón pasa a Detener). El dock le da `model.is_busy`, así el
## composer lee el estado de la sesión en vez de guardar una copia (m13-14). Sin asignar: nunca.
## Como `mention_provider`: un Callable, no un método.
var busy_provider: Callable
## () -> bool: hay un One-shot en curso en esta sesión (lo que se escribe guía al agente del run).
## Sin asignar: nunca.
var oneshot_provider: Callable
## Por qué no se puede escribir (sin agentes, m12-15): va de placeholder y apaga el campo.
var _unavailable_text: String = ""
var _enabled: bool = true
## Motivo del bloqueo del envío (límite del plan, con la cuenta regresiva); "" = sin bloqueo.
var _lock_text: String = ""
var _lock_tooltip: String = ""
var _commands: Array = []
var _model_values: PackedStringArray = []
## Fila de abajo y los botones que se esconden cuando no entra (ver _fit_row).
var _row: HBoxContainer
var _mention_button: Button
var _commands_button: Button
var _spacer: Control
## Cuánto se compactó la fila: 0 = completa, 1 = enviar sin texto, 2 = sin medidor, 3 = sin `/`,
## 4 = sin `@`, 5 = sin captura, 6 = el modelo se corta con «…», 7 = también el modo (m12-52).
const MAX_COMPACT_LEVEL := 8
var _compact_level: int = 0
var _fit_queued: bool = false
var _grip: Control
var _dragging: bool = false
var _drag_from_y: float = 0.0
var _drag_start_height: float = 0.0


func setup(accent: Color) -> void:
	_accent = accent


func _ready() -> void:
	_load_history()
	add_theme_constant_override(&"separation", AgentTheme.px(4))
	_suggestions = SuggestionList.new()
	_suggestions.picked.connect(_on_suggestion_picked)
	add_child(_suggestions)
	add_to_group(GROUP)
	_grip = _make_grip()
	add_child(_grip)
	_chips = HFlowContainer.new()
	_chips.visible = false
	add_child(_chips)

	_input = CodeEdit.new()
	_input.placeholder_text = I18n.t(PLACEHOLDER)
	_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input.custom_minimum_size.y = AgentTheme.px(MIN_INPUT_HEIGHT)
	_input.scroll_fit_content_height = false
	_input.gutters_draw_line_numbers = false
	_input.auto_brace_completion_enabled = false
	_input.indent_automatic = false
	# La lista de `/` y `@` es propia (SuggestionList): la del CodeEdit se dibuja dentro del texto,
	# que tiene 72 px de alto, y mostraba una sola fila.
	_input.code_completion_enabled = false
	_input.highlight_current_line = false
	_input.caret_blink = true
	_input.gui_input.connect(_on_input_gui_input)
	_input.text_changed.connect(_update_send_button)
	_input.text_changed.connect(update_height)
	_input.resized.connect(update_height)
	_input.resized.connect(_fit_scroll)
	_input.text_changed.connect(_refresh_suggestions)
	_input.text_changed.connect(func() -> void:
		if not _recalling:
			_history_index = -1)
	_input.caret_changed.connect(_refresh_suggestions)
	_input.focus_exited.connect(func() -> void: _close_suggestions())
	_input.focus_entered.connect(queue_redraw)
	_input.focus_exited.connect(queue_redraw)
	# El TextEdit consulta primero el forwarding: el texto arrastrado lo sigue manejando él.
	_input.set_drag_forwarding(Callable(), _can_drop_files, _drop_files)
	add_child(_input)

	var row := HBoxContainer.new()
	_row = row
	add_child(row)
	_mention_button = _icon_button("@", I18n.t("Mention a node or file"), _insert_prefix.bind("@"))
	row.add_child(_mention_button)
	_screenshot_button = _icon_button("", I18n.t(SCREENSHOT_TOOLTIP), func() -> void: screenshot_requested.emit())
	_screenshot_button.icon = AgentTheme.icon(&"Image")
	if _screenshot_button.icon == null:
		_screenshot_button.text = "▣"
	row.add_child(_screenshot_button)
	_commands_button = _icon_button("/", I18n.t("Agent commands"), _insert_prefix.bind("/"))
	row.add_child(_commands_button)
	# Los tres de arriba quedan ocultos detrás del «+» (m12-18).
	for button: Button in [_mention_button, _screenshot_button, _commands_button]:
		button.visible = false
	_add_menu = MenuButton.new()
	_add_menu.name = "AddMenu"
	_add_menu.flat = true
	_add_menu.icon = AgentTheme.icon(&"Add")
	if _add_menu.icon == null:
		_add_menu.text = "+"
	_add_menu.tooltip_text = I18n.t("Add: a node or file, an image of the game, an agent command")
	var add_popup := _add_menu.get_popup()
	add_popup.add_item(I18n.t("Node or file (@)"), ADD_MENTION)
	add_popup.add_item(I18n.t("Image of the game"), ADD_IMAGE)
	add_popup.set_item_tooltip(1, I18n.t(SCREENSHOT_TOOLTIP))
	add_popup.add_item(I18n.t("Agent command (/)"), ADD_COMMAND)
	add_popup.add_item(I18n.t("Plan before building (/plan)"), ADD_PLAN)
	add_popup.set_item_tooltip(add_popup.get_item_index(ADD_PLAN), I18n.t(PLAN_TOOLTIP))
	add_popup.set_item_disabled(add_popup.get_item_index(ADD_PLAN), true)
	add_popup.add_item(I18n.t("Recipe…"), ADD_RECIPE)
	add_popup.set_item_tooltip(add_popup.get_item_index(ADD_RECIPE), I18n.t("A reusable request of the project, with parameters and checks (/recipe)"))
	add_popup.id_pressed.connect(func(id: int) -> void:
		if id == ADD_IMAGE:
			screenshot_requested.emit()
		elif id == ADD_PLAN:
			plan_requested.emit()
		elif id == ADD_RECIPE:
			recipe_requested.emit()
		else:
			_insert_prefix("@" if id == ADD_MENTION else "/"))
	row.add_child(_add_menu)
	row.move_child(_add_menu, 0)
	_spacer = Control.new()
	_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_spacer)
	_meter = Label.new()
	_meter.add_theme_color_override(&"font_color", AgentTheme.MUTED)
	_meter.tooltip_text = I18n.t("Context used")
	_meter.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and _meter.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND:
			handoff_requested.emit())
	row.add_child(_meter)
	_plan_button = _icon_button("", I18n.t(PLAN_TOOLTIP), func() -> void: plan_requested.emit())
	_plan_button.name = "PlanButton"
	_plan_button.icon = AgentTheme.icon(&"FileList")
	if _plan_button.icon == null:
		_plan_button.text = "☰"
	_plan_button.visible = false
	row.add_child(_plan_button)
	_mode_button = OptionButton.new()
	_mode_button.flat = true
	_mode_button.fit_to_longest_item = false
	_mode_button.add_theme_color_override(&"font_color", _accent)
	_mode_button.add_theme_color_override(&"font_hover_color", _accent.lightened(0.2))
	_mode_button.add_theme_color_override(&"font_pressed_color", _accent)
	_mode_button.add_theme_color_override(&"font_focus_color", _accent)
	_mode_button.visible = false
	# Píldora (m12-18): que se lea como un control y no como un enlace.
	_mode_button.flat = false
	_mode_button.add_theme_stylebox_override(&"normal", AgentTheme.panel(Color(_accent, 0.12), Color(_accent, 0.45), 10, 4))
	_mode_button.add_theme_stylebox_override(&"hover", AgentTheme.panel(Color(_accent, 0.2), Color(_accent, 0.6), 10, 4))
	_mode_button.add_theme_stylebox_override(&"pressed", AgentTheme.panel(Color(_accent, 0.25), Color(_accent, 0.7), 10, 4))
	_mode_button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	_mode_button.item_selected.connect(func(index: int) -> void:
		_refresh_mode_strip()
		mode_selected.emit(_mode_button.get_item_id(index)))
	# El modo a la izquierda, junto a «+» (m21-10); Enviar queda solo a la derecha.
	row.add_child(_build_mode_strip())
	row.move_child(_mode_strip, _add_menu.get_index() + 1)
	row.add_child(_mode_button)
	row.move_child(_mode_button, _mode_strip.get_index() + 1)
	# Lo que hace el modo elegido, solo en la caja de la app (m21-19): en el dock va en el tooltip.
	_mode_hint = Label.new()
	_mode_hint.name = "ModeHint"
	_mode_hint.visible = false
	_mode_hint.add_theme_color_override(&"font_color", AgentTheme.MUTED)
	_mode_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_mode_hint.clip_text = true
	_mode_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_mode_hint)
	row.move_child(_mode_hint, _mode_button.get_index() + 1)
	set_modes(_modes)
	if _current_mode >= 0:
		set_current_mode(_current_mode)
	_model_button = OptionButton.new()
	_model_button.flat = true
	_model_button.fit_to_longest_item = false
	_model_button.tooltip_text = I18n.t("Model")
	_model_button.visible = false
	_model_button.item_selected.connect(func(index: int) -> void: model_selected.emit(_model_values[index]))
	row.add_child(_model_button)
	_send_button = Button.new()
	_send_button.pressed.connect(_on_send_pressed)
	AgentTheme.style_accent_button(_send_button, _accent, 4, 4)
	row.add_child(_send_button)
	set_usage(0, 0)
	_update_send_button()
	row.resized.connect(_queue_fit)


func _enter_tree() -> void:
	var guard := _size_guard()
	if guard and not guard.resized.is_connected(_queue_fit):
		guard.resized.connect(_queue_fit)
	if guard and not guard.resized.is_connected(update_height):
		guard.resized.connect(update_height)
	_queue_fit()


func _exit_tree() -> void:
	var guard := _size_guard()
	if guard and guard.resized.is_connected(_queue_fit):
		guard.resized.disconnect(_queue_fit)
	if guard and guard.resized.is_connected(update_height):
		guard.resized.disconnect(update_height)


# --- alto del texto (m17-22) ---------------------------------------------------------------------

## Manija arriba del composer: arrastrar fija el alto, doble clic vuelve a seguir al texto.
func _make_grip() -> Control:
	var grip := Control.new()
	grip.name = "ResizeGrip"
	grip.custom_minimum_size.y = AgentTheme.px(6)
	grip.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	grip.tooltip_text = I18n.t("Drag to resize the message box; double-click to fit it to the text")
	grip.draw.connect(func() -> void:
		var center := grip.size / 2.0
		var half := float(AgentTheme.px(16))
		var color := Color(AgentTheme.MUTED, 0.8 if _dragging or grip.get_global_rect().has_point(grip.get_global_mouse_position()) else 0.35)
		grip.draw_line(center - Vector2(half, 0), center + Vector2(half, 0), color, AgentTheme.px(2)))
	grip.mouse_entered.connect(grip.queue_redraw)
	grip.mouse_exited.connect(grip.queue_redraw)
	grip.gui_input.connect(_on_grip_input)
	return grip


func _on_grip_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed and button.double_click:
			_dragging = false
			set_manual_height(0.0)
		elif button.pressed:
			_dragging = true
			_drag_from_y = button.global_position.y
			_drag_start_height = _input.custom_minimum_size.y
		elif _dragging:
			_dragging = false
			set_manual_height(_manual_height)
		_grip.queue_redraw()
		_grip.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var wanted := _drag_start_height + _drag_from_y - (event as InputEventMouseMotion).global_position.y
		_manual_height = clampf(wanted, AgentTheme.px(MIN_INPUT_HEIGHT), _max_height(MANUAL_MAX_RATIO)) / AgentTheme.editor_scale()
		update_height()
		_grip.accept_event()


## Fija el alto a mano (0 = que siga al texto), lo guarda y lo aplica en todas las pestañas.
func set_manual_height(height: float) -> void:
	_manual_height = maxf(height, 0.0)
	if AgentTheme.has_editor():
		AgentTheme.editor().get_editor_settings().set_setting(SETTING_HEIGHT, _manual_height)
	if is_inside_tree():
		get_tree().call_group(GROUP, &"update_height")
	else:
		update_height()


func manual_height() -> float:
	if _manual_height < 0.0:
		_manual_height = 0.0
		if AgentTheme.has_editor() and AgentTheme.editor().get_editor_settings().has_setting(SETTING_HEIGHT):
			_manual_height = maxf(float(AgentTheme.editor().get_editor_settings().get_setting(SETTING_HEIGHT)), 0.0)
	return _manual_height


## En la ventana de la app (m21-16): chips, texto y la fila de abajo en una sola caja, como en el
## diseño. La caja se dibuja `BOX_PAD` px por fuera del composer: el que lo contiene deja ese margen.
const BOX_PAD := 10.0
var _boxed := false


func _refresh_mode_hint() -> void:
	if _mode_hint == null:
		return
	var hint := ""
	for mode: Dictionary in _modes:
		if int(mode.get("id", -1)) == _current_mode:
			hint = str(mode.get("hint", ""))
	_mode_hint.text = hint
	_mode_hint.visible = _boxed and not hint.is_empty()


func set_boxed(on: bool) -> void:
	_boxed = on
	_refresh_mode_hint()
	if on:
		var plain := StyleBoxEmpty.new()
		plain.content_margin_left = AgentTheme.px(2)
		plain.content_margin_right = AgentTheme.px(2)
		plain.content_margin_top = AgentTheme.px(4)
		plain.content_margin_bottom = AgentTheme.px(4)
		for state: StringName in [&"normal", &"focus", &"read_only"]:
			_input.add_theme_stylebox_override(state, plain)
		if not sort_children.is_connected(queue_redraw):
			sort_children.connect(queue_redraw)
	queue_redraw()


func _draw() -> void:
	if not _boxed or not is_instance_valid(_input):
		return
	var top := (_chips.position.y if _chips.visible else _input.position.y)
	var pad := AgentTheme.px(BOX_PAD)
	var border := AgentTheme.APP_BORDER.lightened(0.12) if _input.has_focus() else AgentTheme.APP_BORDER
	draw_style_box(AgentTheme.panel(AgentTheme.APP_SURFACE, border, 12.0, 0.0), Rect2(-pad, top - pad, size.x + 2 * pad, size.y - top + 2 * pad))


func update_height() -> void:
	if not is_instance_valid(_input):
		return
	var target := target_height(_content_height(), manual_height() * AgentTheme.editor_scale(), _reference_height(), AgentTheme.px(MIN_INPUT_HEIGHT))
	if not is_equal_approx(_input.custom_minimum_size.y, target):
		_input.custom_minimum_size.y = target


## Al crecer, el scroll quedaba como en el alto anterior (las últimas líneas arriba y aire abajo).
## Solo se recorta el sobrante: si el usuario subió a leer, el scroll no salta al cursor (revisión m17).
func _fit_scroll() -> void:
	if not is_instance_valid(_input):
		return
	var max_scroll := maxf(0.0, _input.get_total_visible_line_count() - _input.get_visible_line_count())
	if _input.scroll_vertical > max_scroll:
		_input.scroll_vertical = max_scroll


## Alto del texto: el fijado a mano (hasta MANUAL_MAX_RATIO de `reference`) o el del contenido
## (hasta AUTO_MAX_RATIO), nunca menos que `minimum`.
static func target_height(content: float, manual: float, reference: float, minimum: float) -> float:
	if manual > 0.0:
		return clampf(manual, minimum, maxf(minimum, reference * MANUAL_MAX_RATIO))
	return clampf(content, minimum, maxf(minimum, reference * AUTO_MAX_RATIO))


func _content_height() -> float:
	# Con las líneas cortadas por el ancho, sin recorrerlas una por una en cada tecla (revisión m17).
	var lines := _input.get_total_visible_line_count()
	var style := _input.get_theme_stylebox(&"normal")
	var margins := style.get_minimum_size().y if style else 0.0
	return lines * _input.get_line_height() + margins + AgentTheme.px(4)


func _max_height(ratio: float) -> float:
	return maxf(AgentTheme.px(MIN_INPUT_HEIGHT), _reference_height() * ratio)


## Alto del dock (o del panel) donde está el composer.
func _reference_height() -> float:
	var guard := _size_guard()
	if guard:
		return guard.size.y
	var parent := get_parent_control()
	while parent != null and parent.get_parent_control() != null:
		parent = parent.get_parent_control()
	return parent.size.y if parent else get_viewport_rect().size.y


func current_text() -> String:
	return _input.text


func clear() -> void:
	_input.text = ""
	_update_send_button()
	update_height()


## Pone `text` en el composer para seguir editándolo (después de lo que ya haya escrito).
func insert_text(text: String) -> void:
	_input.text = text if _input.text.strip_edges().is_empty() else _input.text.rstrip("\n") + "\n" + text
	_input.set_caret_line(_input.get_line_count() - 1)
	_input.set_caret_column(_input.get_line(_input.get_line_count() - 1).length())
	_input.grab_focus()
	_update_send_button()
	update_height()


func focus() -> void:
	_input.grab_focus()


## Cambió el estado de la sesión o del One-shot: se vuelven a leer `busy_provider` y `oneshot_provider`
## (placeholder, Enviar/Detener y el ancho de la fila).
func refresh_state() -> void:
	_update_placeholder()
	_update_send_button()
	_queue_fit()


func _is_busy() -> bool:
	return busy_provider.is_valid() and busy_provider.call()


func _is_oneshot_active() -> bool:
	return oneshot_provider.is_valid() and oneshot_provider.call()


func _update_placeholder() -> void:
	var text := _unavailable_text
	if text.is_empty():
		text = I18n.t(PLACEHOLDER_ONESHOT) if _is_oneshot_active() else (I18n.t(PLACEHOLDER_BUSY) if _is_busy() else I18n.t(PLACEHOLDER))
	if _input.placeholder_text != text:
		_input.placeholder_text = text


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	_input.editable = _enabled and _unavailable_text.is_empty()
	_update_send_button()


## `text` no vacío: el composer no se puede usar y dice por qué («Agregá un agente para empezar»).
func set_unavailable(text: String) -> void:
	if text == _unavailable_text:
		return
	_unavailable_text = text
	_update_placeholder()
	set_enabled(_enabled)


## Bloquea el envío mientras dure el límite del plan (spec §10.1). `text` va en el botón.
func set_locked(text: String, tooltip: String = "") -> void:
	if text == _lock_text and tooltip == _lock_tooltip:
		return  # el dock la llama cada segundo con lo mismo
	_lock_text = text
	_lock_tooltip = tooltip
	_update_send_button()
	_queue_fit()


## Un indicador más en la fila de abajo, antes del medidor de contexto (la cuota del plan).
func add_status_control(control: Control) -> void:
	_meter.get_parent().add_child(control)
	_meter.get_parent().move_child(control, _meter.get_index())
	control.visibility_changed.connect(_queue_fit)
	_queue_fit()


## «Planificar» se ofrece (sesión libre, fuera del One-shot): el ícono al lado del modo y el ítem del «+».
func set_plan_available(available: bool) -> void:
	if _plan_button == null:
		return
	var popup := _add_menu.get_popup()
	popup.set_item_disabled(popup.get_item_index(ADD_PLAN), not available)
	if available == _plan_available:
		return
	_plan_available = available
	_plan_button.visible = available and _compact_level < 4
	_queue_fit()


func set_commands(commands: Array) -> void:
	_commands = commands


func set_screenshot_available(available: bool) -> void:
	_screenshot_button.disabled = not available
	_screenshot_button.tooltip_text = I18n.t(SCREENSHOT_TOOLTIP) if available else I18n.t("The agent does not accept images")
	var popup := _add_menu.get_popup()
	popup.set_item_disabled(popup.get_item_index(ADD_IMAGE), not available)
	popup.set_item_tooltip(popup.get_item_index(ADD_IMAGE), _screenshot_button.tooltip_text)


func set_usage(used: int, total: int) -> void:
	_queue_fit()
	if total <= 0:
		# Sin el ancho reservado: vacío y con los 61 px de «100 %», la fila creía que entraba y ensanchaba el dock.
		_meter.custom_minimum_size.x = 0.0
		_meter.text = ""
		return
	var ratio := float(used) / float(total)
	# El porcentaje siempre al lado del anillo (m12-18); los tokens, en el tooltip.
	# Siempre el ancho de «100 %» (m12-51): si no, cada usage_update cambiaba el ancho de la fila; con
	# el dock justo la compactación iba y venía (el medidor aparecía y desaparecía) y todo se corría
	# bajo el mouse, que cerraba el tooltip del anillo, el plan, el modo, el modelo y Enviar. Lo mide
	# el Label mismo (m12-53): con el tema del editor el estilo suma márgenes que la fuente sola no
	# cuenta, y el medidor crecía igual 7 px.
	_meter.custom_minimum_size.x = reserved_width(_meter, "100 %")
	_meter.text = "%d %%" % int(ratio * 100.0)
	var tooltip := I18n.t("Context used: %d%%") % int(ratio * 100.0) + " · %s / %s" % [_short_number(used), _short_number(total)]
	var high := ratio >= METER_SHOW_RATIO
	_meter.add_theme_color_override(&"font_color", AgentTheme.WARNING if high else AgentTheme.MUTED)
	# Alto, el porcentaje lleva a seguir en una sesión nueva (m11-35).
	if high:
		tooltip += "\n" + I18n.t("Click: continue in a new session with a summary…")
	# Llega con cada usage_update: con el mouse encima, el tooltip abierto no se cierra (m12-51).
	HoverTooltip.set_text(_meter, tooltip)
	_meter.mouse_filter = Control.MOUSE_FILTER_STOP if high else Control.MOUSE_FILTER_PASS
	_meter.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if high else Control.CURSOR_ARROW


## Los modos del harness, en orden: `{id, label, tooltip, icon?}` (ya traducidos), o `{separator}` con
## el título de un grupo (los modos del proyecto, m11-39). `icon`: un ícono del editor por nombre.
func set_modes(modes: Array[Dictionary]) -> void:
	_modes = modes
	if _mode_button == null:
		return  # se aplica al armar el composer
	_mode_button.clear()
	for mode: Dictionary in modes:
		if mode.has("separator"):
			_mode_button.add_separator(str(mode.separator))
			continue
		var icon := _editor_icon(str(mode.get("icon", "")))
		if icon:
			_mode_button.add_icon_item(icon, str(mode.label), int(mode.id))
		else:
			_mode_button.add_item(str(mode.label), int(mode.id))
		_mode_button.set_item_tooltip(_mode_button.item_count - 1, str(mode.tooltip))
	_mode_button.visible = not modes.is_empty()
	_fill_mode_strip()
	_queue_fit()


func _build_mode_strip() -> PanelContainer:
	_mode_strip = PanelContainer.new()
	_mode_strip.name = "ModeStrip"
	_mode_strip.visible = false
	_mode_strip.add_theme_stylebox_override(&"panel", AgentTheme.panel(Color(0, 0, 0, 0.18), Color(1, 1, 1, 0.12), 8, 2))
	_mode_segments = HBoxContainer.new()
	_mode_segments.add_theme_constant_override(&"separation", AgentTheme.px(2))
	_mode_strip.add_child(_mode_segments)
	_mode_more = MenuButton.new()
	_mode_more.flat = true
	_mode_more.get_popup().id_pressed.connect(choose_mode)
	_mode_segments.add_child(_mode_more)
	return _mode_strip


## Un botón por modo `pinned` y, si hay otros, «⋯» con el resto (con sus separadores).
func _fill_mode_strip() -> void:
	if _mode_strip == null:
		return
	for child: Node in _mode_segments.get_children():
		if child != _mode_more:
			_mode_segments.remove_child(child)
			child.queue_free()
	var menu := _mode_more.get_popup()
	menu.clear()
	for mode: Dictionary in _modes:
		if mode.has("separator"):
			menu.add_separator(str(mode.separator))
		elif mode.get("pinned", false):
			var button := Button.new()
			button.text = str(mode.label)
			button.tooltip_text = "%s: %s" % [I18n.t("Mode"), mode.tooltip]
			button.focus_mode = Control.FOCUS_NONE
			button.set_meta(&"mode", int(mode.id))
			button.pressed.connect(choose_mode.bind(int(mode.id)))
			_mode_segments.add_child(button)
		else:
			menu.add_item(str(mode.label), int(mode.id))
			menu.set_item_tooltip(menu.item_count - 1, str(mode.tooltip))
	_mode_segments.move_child(_mode_more, -1)
	_mode_more.visible = menu.item_count > 0
	_refresh_mode_strip()


## Si hay botones que mostrar: con un solo modo a la vista no vale la pena, queda el desplegable.
func _strip_usable() -> bool:
	return _mode_segments != null and _mode_segments.get_child_count() - 1 >= 2


## Botones o desplegable según el nivel de compactación, y el modo elegido resaltado. Un modo que no
## está a la vista se muestra en «⋯» con su nombre, para que se vea cuál es.
## Los modos del menú «Más», por nombre.
func _other_mode_names() -> PackedStringArray:
	var names: PackedStringArray = []
	var menu := _mode_more.get_popup()
	for i in menu.item_count:
		if not menu.is_item_separator(i):
			names.append(menu.get_item_text(i))
	return names


func _refresh_mode_strip() -> void:
	if _mode_strip == null:
		return
	var strip := _compact_level == 0 and _strip_usable()
	_mode_strip.visible = strip
	_mode_button.visible = not _modes.is_empty() and not strip
	var current := _mode_button.get_selected_id()
	var in_strip := false
	for child: Node in _mode_segments.get_children():
		var button := child as Button
		var selected := button != _mode_more and int(button.get_meta(&"mode", -1)) == current
		in_strip = in_strip or selected
		_style_mode_segment(button, selected)
	if _mode_more.visible:
		var other := not in_strip and _mode_button.selected >= 0
		# «Más ▾» y no «⋯»: con los tres puntos no se entendía que ahí estaban los otros modos.
		_mode_more.text = (_mode_button.get_item_text(_mode_button.selected) if other else I18n.t("More")) + " ▾"
		_mode_more.tooltip_text = ("%s: %s\n" % [I18n.t("Mode"), _mode_button.get_item_tooltip(_mode_button.selected)] if other else "") + I18n.t("Other modes: %s") % ", ".join(_other_mode_names())
		_style_mode_segment(_mode_more, other)


func _style_mode_segment(button: Button, selected: bool) -> void:
	var bg := Color(_accent, 0.22) if selected else Color.TRANSPARENT
	for state: StringName in [&"normal", &"pressed", &"focus"]:
		button.add_theme_stylebox_override(state, AgentTheme.panel(bg, Color.TRANSPARENT, 6, 4))
	button.add_theme_stylebox_override(&"hover", AgentTheme.panel(Color(_accent, 0.3) if selected else Color(1, 1, 1, 0.08), Color.TRANSPARENT, 6, 4))
	var color := _accent if selected else AgentTheme.font_color()
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		button.add_theme_color_override(state, color)


## El ícono del editor `name` («TileMap»), o null si no hay uno así (o no hay editor).
func _editor_icon(icon_name: String) -> Texture2D:
	if icon_name.is_empty() or not AgentTheme.has_editor() or AgentTheme.editor().get_editor_theme() == null:
		return null
	var theme: Theme = AgentTheme.editor().get_editor_theme()
	return theme.get_icon(icon_name, &"EditorIcons") if theme.has_icon(icon_name, &"EditorIcons") else null


func set_current_mode(mode: int) -> void:
	_current_mode = mode
	if _mode_button == null:
		return
	var index := _mode_button.get_item_index(mode) if mode >= 0 else -1
	if index >= 0:
		_mode_button.select(index)
		_refresh_mode_tooltip()
		_refresh_mode_strip()
		_refresh_mode_hint()
		_queue_fit()  # otro nombre, otro ancho


## Cortado con «…» (último nivel de compactación), el tooltip empieza con el nombre entero.
func _refresh_mode_tooltip() -> void:
	var index := _mode_button.selected
	if index < 0:
		return
	var tooltip := "%s: %s" % [I18n.t("Mode"), _mode_button.get_item_tooltip(index)]
	_mode_button.tooltip_text = (_mode_button.get_item_text(index) + "\n" + tooltip) if _compact_level >= 8 else tooltip


## Elige un modo como si lo hiciera el usuario (para las pruebas del dock).
func choose_mode(mode: int) -> void:
	var index := _mode_button.get_item_index(mode)
	if index >= 0:
		_mode_button.select(index)
		_mode_button.item_selected.emit(index)


## `option` es la configOption "model" del agente (o {} para ocultar el selector). `tooltip`, si no está
## vacío, dice para qué modo se recuerda lo que se elija (m11-38).
func set_model_option(option: Dictionary, tooltip: String = "") -> void:
	_model_button.tooltip_text = tooltip if not tooltip.is_empty() else I18n.t("Model")
	_model_button.clear()
	_model_values.clear()
	var options: Variant = option.get("options", [])
	if not options is Array or (options as Array).is_empty():
		_model_button.visible = false
		_queue_fit()
		return
	var current := str(option.get("currentValue", ""))
	for item: Variant in options:
		if not item is Dictionary:
			continue
		_model_values.append(str(item.get("value", "")))
		var name := str(item.get("name", item.get("value", "")))
		var label := model_label(item, options)
		_model_button.add_item(label)
		# La opción por defecto conserva su nombre original en el tooltip («Default (recommended)»).
		_model_button.set_item_tooltip(_model_button.item_count - 1, name if label != name else str(item.get("description", "")))
		if str(item.get("value", "")) == current:
			_model_button.select(_model_button.item_count - 1)
	_model_button.visible = true
	_queue_fit()


## Abre la lista del selector de modelo («Cambiar» en el aviso del modelo de un modo, m11-38).
func open_model_selector() -> void:
	if _model_button.visible:
		_model_button.show_popup()


## Nombre de una opción del selector. La opción "default" de Claude Code se llama «Default
## (recommended)» y trae el modelo en la descripción: se muestra «Opus 5.5 (default)».
static func model_label(item: Dictionary, options: Array) -> String:
	var name := str(item.get("name", item.get("value", "")))
	if str(item.get("value", "")) != "default":
		return name
	var model := str(item.get("description", "")).strip_edges()
	for other: Variant in options:
		if other is Dictionary and other != item and str(other.get("name", "")) == model and not model.is_empty():
			return I18n.t("%s (default)") % model
	return name


## Chips de contexto: `[{id, label, tooltip, icon?}]`. El chip lleva a lo que nombra; su ✕ lo saca.
func set_chips(chips: Array[Dictionary], add_callback: Callable = Callable()) -> void:
	for child: Node in _chips.get_children():
		child.queue_free()
	for chip: Dictionary in chips:
		var box := PanelContainer.new()
		box.add_theme_stylebox_override(&"panel", AgentTheme.panel(Color(1, 1, 1, 0.06), Color(1, 1, 1, 0.12), 10, 0))
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 0)
		box.add_child(row)
		var button := Button.new()
		button.name = "Open"
		button.flat = true
		button.text = chip.label
		button.icon = chip.get("icon")
		button.tooltip_text = str(chip.get("tooltip", ""))
		button.add_theme_font_size_override(&"font_size", AgentTheme.px(12))
		button.pressed.connect(func() -> void: context_chip_pressed.emit(str(chip.id)))
		row.add_child(button)
		var remove := Button.new()
		remove.name = "Remove"
		remove.flat = true
		remove.text = "✕"
		remove.tooltip_text = I18n.t("Remove from the context")
		remove.add_theme_font_size_override(&"font_size", AgentTheme.px(12))
		remove.pressed.connect(func() -> void: context_chip_removed.emit(str(chip.id)))
		row.add_child(remove)
		_chips.add_child(box)
	if add_callback.is_valid():
		var add := Button.new()
		add.text = I18n.t("+ context")
		add.flat = true
		add.add_theme_font_size_override(&"font_size", AgentTheme.px(12))
		add.pressed.connect(add_callback)
		_chips.add_child(add)
	_chips.visible = _chips.get_child_count() > 0


func has_chips() -> bool:
	return _chips.get_child_count() > 0


func _icon_button(text: String, tooltip: String, callback: Callable) -> Button:
	var button := Button.new()
	button.flat = true
	button.text = text
	button.tooltip_text = tooltip
	button.pressed.connect(callback)
	return button


func _insert_prefix(prefix: String) -> void:
	_input.grab_focus()
	_input.insert_text_at_caret(prefix)


func _on_send_pressed() -> void:
	if _is_busy():
		cancel_requested.emit()
	else:
		_submit()


func _submit(follow: bool = false) -> void:
	var value := _input.text.strip_edges()
	if value.is_empty() or not _lock_text.is_empty():
		return
	_remember(value)
	if follow:
		follow_requested.emit()
	submitted.emit(value)


func _on_input_gui_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if _suggestions.is_open() and _handle_list_key(key):
		_input.accept_event()
		return
	var plain := not (key.is_command_or_control_pressed() or key.shift_pressed or key.alt_pressed)
	if plain and key.keycode == KEY_UP and caret_on_first_row() and _recall(-1):
		_input.accept_event()
		return
	if plain and key.keycode == KEY_DOWN and caret_on_last_row() and _recall(1):
		_input.accept_event()
		return
	if key.keycode == KEY_V and key.is_command_or_control_pressed() and not (key.shift_pressed or key.alt_pressed) and _paste_attachment():
		_input.accept_event()
		return
	if key.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		_input.accept_event()
		if key.shift_pressed:
			_input.insert_text_at_caret("\n")
		else:
			_submit(key.is_command_or_control_pressed())
	elif key.keycode == KEY_ESCAPE and _is_busy():
		_input.accept_event()
		cancel_requested.emit()


## Teclas de la lista abierta: flechas y páginas mueven, Enter o Tab eligen, Esc la cierra.
func _handle_list_key(key: InputEventKey) -> bool:
	var plain := not (key.is_command_or_control_pressed() or key.shift_pressed or key.alt_pressed)
	match key.keycode:
		KEY_UP:
			_suggestions.move(-1)
		KEY_DOWN:
			_suggestions.move(1)
		KEY_PAGEUP:
			_suggestions.move(-SuggestionList.MAX_ROWS)
		KEY_PAGEDOWN:
			_suggestions.move(SuggestionList.MAX_ROWS)
		KEY_ENTER, KEY_KP_ENTER, KEY_TAB:
			if not plain or not _suggestions.pick_selected():
				return false
		KEY_ESCAPE:
			_dismissed_at = int(_word_before_caret().start)
			_close_suggestions()
		_:
			return false
	return true


# --- adjuntos --------------------------------------------------------------------------------------

## Ctrl+V: una imagen o archivos copiados en el portapapeles se adjuntan. false = pegar texto.
func _paste_attachment() -> bool:
	if DisplayServer.clipboard_has_image():
		var image := DisplayServer.clipboard_get_image()
		if image and not image.is_empty():
			image_pasted.emit(image)
			return true
	var paths := clipboard_file_paths(DisplayServer.clipboard_get())
	if paths.is_empty():
		return false
	files_attached.emit(paths)
	return true


## Las rutas de archivos copiados en un gestor de archivos (`file:///…` o rutas absolutas, una por
## línea). Vacío si alguna línea no es un archivo existente: entonces es texto para pegar.
static func clipboard_file_paths(text: String) -> PackedStringArray:
	var paths: PackedStringArray = []
	var lines := text.strip_edges().split("\n", false)
	if lines.is_empty() or lines.size() > PASTED_FILES_LIMIT:
		return paths
	for line: String in lines:
		var path := line.strip_edges()
		if path.begins_with("file://"):
			path = path.trim_prefix("file://").uri_decode()
		if not path.is_absolute_path() or path.begins_with("res://") or not FileAccess.file_exists(path):
			return PackedStringArray()
		paths.append(path)
	return paths


func _can_drop_files(_position: Vector2, data: Variant) -> bool:
	if data is Dictionary and data.get("type") == "nodes" and data.get("nodes") is Array:
		return true
	return data is Dictionary and data.get("type") in ["files", "files_and_dirs"] and data.get("files") is PackedStringArray


## El TextEdit llama a esto con cualquier dato que se suelte (también texto, que después inserta él).
func _drop_files(position: Vector2, data: Variant) -> void:
	if not _can_drop_files(position, data):
		return
	if data.type == "nodes":
		_insert_node_mentions(data.nodes)
		return
	var files: PackedStringArray = data.files
	var paths: PackedStringArray = []
	for path: String in files:
		if not path.ends_with("/"):
			paths.append(path)
	if not paths.is_empty():
		files_attached.emit(paths)


## Escribe `text` donde está el caret, en una línea nueva si es un bloque y el caret no está al
## principio de una línea.
func insert_at_caret(text: String) -> void:
	if text.contains("\n") and _input.get_caret_column() > 0:
		text = "\n" + text
	_input.insert_text_at_caret(text)
	_input.grab_focus()
	_update_send_button()
	update_height()


## Escribe «@ruta » donde está el caret (m11-37: lo señalado en el juego).
func insert_mention(path: String) -> void:
	_input.insert_text_at_caret("@%s " % path)
	_input.grab_focus()
	_update_send_button()
	update_height()


## Nodos arrastrados desde el Scene Tree (m11-08): se escriben como @ruta relativa a la escena.
func _insert_node_mentions(nodes: Array) -> void:
	var root: Node = AgentTheme.editor().get_edited_scene_root() if AgentTheme.has_editor() else null
	var mentions: PackedStringArray = []
	for path: Variant in nodes:
		var node := get_tree().root.get_node_or_null(path) if path is NodePath else null
		if node and root and (node == root or root.is_ancestor_of(node)):
			mentions.append("@" + ("." if node == root else String(root.get_path_to(node))))
	if not mentions.is_empty():
		_input.insert_text_at_caret(" ".join(mentions) + " ")
		_input.grab_focus()


# --- historial de prompts ------------------------------------------------------------------------

## ↑ trae el prompt anterior solo desde la primera fila que se ve: una línea larga que se parte en
## varias filas cuenta como una sola línea para get_caret_line, y ↑ tiene que subir el cursor por esas
## filas antes de ir al historial.
func caret_on_first_row() -> bool:
	return _input.get_caret_line() == 0 and _input.get_caret_wrap_index() == 0


## ↓ va al prompt siguiente solo desde la última fila que se ve.
func caret_on_last_row() -> bool:
	var last := _input.get_line_count() - 1
	return _input.get_caret_line() == last and _input.get_caret_wrap_index() == _input.get_line_wrap_count(last)


## `direction` -1: uno más viejo; 1: uno más nuevo (después del más nuevo, el borrador). false si no
## hay a dónde ir (la flecha mueve el caret como siempre).
func _recall(direction: int) -> bool:
	if _history.is_empty():
		return false
	var index := _history_index
	if direction < 0:
		if index == 0:
			return false
		if index == -1:
			_draft = _input.text
			index = _history.size()
		index -= 1
	else:
		if index == -1:
			return false
		index += 1
		if index >= _history.size():
			index = -1
	_history_index = index
	_recalling = true
	_input.text = _history[index] if index >= 0 else _draft
	_recalling = false
	_input.set_caret_line(_input.get_line_count() - 1)
	_input.set_caret_column(_input.get_line(_input.get_line_count() - 1).length())
	_update_send_button()
	update_height()
	return true


func _remember(value: String) -> void:
	_history_index = -1
	_draft = ""
	if not _history.is_empty() and _history[_history.size() - 1] == value:
		return
	_history.append(value)
	if _history.size() > HISTORY_LIMIT:
		_history = _history.slice(_history.size() - HISTORY_LIMIT)
	_save_history()


func _load_history() -> void:
	if history_path.is_empty() or not FileAccess.file_exists(history_path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(history_path))
	if data is Array:
		for item: Variant in data:
			if item is String and not (item as String).is_empty():
				_history.append(item)
		if _history.size() > HISTORY_LIMIT:
			_history = _history.slice(_history.size() - HISTORY_LIMIT)


func _save_history() -> void:
	if history_path.is_empty():
		return
	AtomicFile.write_text(history_path, JSON.stringify(Array(_history)))


## Abre, filtra o cierra la lista según la palabra que se está escribiendo: `/` al comienzo del
## mensaje (comandos del agente) o `@` (nodos de la escena y archivos).
func _refresh_suggestions() -> void:
	var word := _word_before_caret()
	var text: String = word.text
	var is_command: bool = text.begins_with("/") and word.start == 0 and _input.get_caret_line() == 0
	var is_mention := text.begins_with("@")
	var line_text := _input.get_line(0)
	var is_recipe: bool = not recipe_names.is_empty() and _input.get_caret_line() == 0 and int(word.start) == RECIPE_COMMAND.length() + 1 \
		and line_text.begins_with(RECIPE_COMMAND + " ")
	if is_recipe and _input.has_focus() and int(word.start) != _dismissed_at:
		var recipes: Array[Dictionary] = []
		for name: String in recipe_names:
			recipes.append({"label": name, "insert": name, "key": name.to_lower()})
		_suggestions.show_items(I18n.t("Recipes"), _filter(recipes, text.to_lower()))
		return
	if not (is_command or is_mention) or not _input.has_focus():
		_dismissed_at = -1
		_close_suggestions()
		return
	if int(word.start) == _dismissed_at:
		return
	var query := text.substr(1).to_lower()
	if is_command:
		var items: Array[Dictionary] = []
		for command: Dictionary in HARNESS_COMMANDS:
			var available := {"plan": _plan_available, "handoff": handoff_available, "remember": remember_available, "second_opinion": second_opinion_available, "recipe": not recipe_names.is_empty()}
			if not available.get(command.needs, true):
				continue
			items.append({"label": "/" + str(command.name), "detail": I18n.t(str(command.description)), "insert": "/" + str(command.name), "key": str(command.name)})
		for command: Variant in _commands:
			if command is Dictionary:
				var name := str(command.get("name", ""))
				if name in ["plan", "handoff", "remember", "recordar", "recipe"]:
					continue  # /plan lo resuelve el harness (m11-58): el del agente no llega
				items.append({"label": "/" + name, "detail": str(command.get("description", "")), "insert": "/" + name, "key": name.to_lower()})
		_suggestions.show_items(I18n.t("Commands"), _filter(items, query),
			"" if not _commands.is_empty() else I18n.t("The agent publishes its commands when the session starts."))
	else:
		if not _suggestions.is_open() or _mention_cache.is_empty():
			_mention_cache = mention_provider.call() if mention_provider.is_valid() else []
		var items: Array[Dictionary] = []
		for option: Variant in _mention_cache:
			if option is Dictionary:
				items.append({"label": str(option.label), "insert": "@" + str(option.insert), "key": str(option.label).to_lower()})
		_suggestions.show_items(I18n.t("Nodes and files"), _filter(items, query))


## Los que empiezan con `query` primero, después los que la contienen.
static func _filter(items: Array[Dictionary], query: String) -> Array[Dictionary]:
	if query.is_empty():
		return items.slice(0, LIST_LIMIT)
	var starts: Array[Dictionary] = []
	var contains: Array[Dictionary] = []
	for item: Dictionary in items:
		var key: String = item.key
		if key.begins_with(query) or key.get_file().begins_with(query):
			starts.append(item)
		elif key.contains(query):
			contains.append(item)
	return (starts + contains).slice(0, LIST_LIMIT)


## Reemplaza la palabra (`/co`, `@pla`) por la opción y un espacio, en un solo paso de deshacer.
func _on_suggestion_picked(item: Dictionary) -> void:
	var word := _word_before_caret()
	var line := _input.get_caret_line()
	var column := _input.get_caret_column()
	_input.begin_complex_operation()
	_input.remove_text(line, int(word.start), line, column)
	_input.set_caret_column(int(word.start))
	_input.insert_text_at_caret(str(item.insert) + " ")
	_input.end_complex_operation()
	_close_suggestions()


func _close_suggestions() -> void:
	_mention_cache = []
	if _suggestions and _suggestions.is_open():
		_suggestions.close()


## {text, start}: la palabra entre el último espacio y el caret.
func _word_before_caret() -> Dictionary:
	var line := _input.get_line(_input.get_caret_line()).left(_input.get_caret_column())
	var start := maxi(line.rfind(" "), line.rfind("\t")) + 1
	return {"text": line.substr(start), "start": start}


func _update_send_button() -> void:
	if _send_button == null:
		return
	var short := _compact_level >= 2
	if _is_busy():
		_send_button.text = "■" if short else "■ " + I18n.t("Stop")
		_send_button.tooltip_text = I18n.t("Stop the turn (Esc). Enter queues what you typed.")
		_send_button.disabled = false
	elif not _lock_text.is_empty():
		_send_button.text = _lock_text
		_send_button.tooltip_text = _lock_tooltip
		_send_button.disabled = true
	else:
		_send_button.text = "➤" if short else I18n.t("Send") + " ➤"
		_send_button.tooltip_text = I18n.t("Send (Enter). Ctrl+Enter sends and follows the agent; Shift+Enter adds a new line.")
		_send_button.disabled = not _input.editable or _input.text.strip_edges().is_empty()


## El último cambio de compactación (de, a, cuándo): ver _fit_row.
const FIT_SETTLE_MS := 250
var _last_fit_from: int = -1
var _last_fit_to: int = -1
var _last_fit_msec: int = 0
var _fit_retry_pending: bool = false
## Ancho mínimo del selector de modo cortado, sin escalar.
const MODE_CLIPPED_MIN := 70


func _queue_fit() -> void:
	if _fit_queued or _row == null:
		return
	_fit_queued = true
	_fit_row.call_deferred()


## Con el dock angosto, la fila de abajo (con la sesión activa: medidor, cuota, modo, modelo y
## enviar) pide más ancho que el que hay; el MinSizeGuard recorta lo que sobra y el selector de
## modelo y Enviar quedaban cortados. Se compacta de a pasos hasta que entra: Enviar/Detener
## solo con el símbolo, sin el medidor (la cuota y el anillo de contexto siguen), sin `/`, sin `@`
## sin captura (Ctrl+V sigue pegando imágenes) y, si un nombre de modelo largo sigue sin entrar, el
## selector de modelo toma el ancho que queda y corta el nombre con «…» (el tooltip lo muestra). Si ni
## así entra (un modo del proyecto de nombre largo con la escala del editor en 1,33), el modo también
## se corta (m12-52).
func _fit_row() -> void:
	_fit_queued = false
	if _row == null or not is_inside_tree():
		return
	var available := _available_row_width()
	if available <= 0.0:
		return
	var level := 0
	while level < MAX_COMPACT_LEVEL and _row_width(level) > available:
		level += 1
	if level == _compact_level:
		return
	# Sin vaivén: en 4.8 el ancho disponible se mide antes de que la fila se reacomode, así que
	# compactar hace que la medida siguiente diga que entra, descompactar que no entra, y así sin fin
	# (llena la cola de mensajes y el editor se cae). Deshacer el último cambio enseguida no se hace;
	# un cambio de ancho de verdad (mover el divisor) vuelve a pedir el ajuste después.
	var now := Time.get_ticks_msec()
	if level == _last_fit_from and _compact_level == _last_fit_to and now - _last_fit_msec < FIT_SETTLE_MS:
		# Pero se vuelve a medir pasado el margen (m12-52): si el ancho cambió de verdad (el divisor se
		# movió rápido, 400 → 320 px) no hay otro resize que lo pida, la fila quedaba ancha y empujaba el
		# dock. Para entonces la fila ya se reacomodó y la medida es la real: no vuelve el vaivén.
		_retry_fit_later(FIT_SETTLE_MS - (now - _last_fit_msec))
		return
	_last_fit_from = _compact_level
	_last_fit_to = level
	_last_fit_msec = now
	_compact_level = level
	_refresh_mode_strip()
	_meter.visible = level < 3
	_plan_button.visible = _plan_available and level < 4
	# Con overrun el texto deja de contar en el mínimo del botón: solo en el último nivel.
	_model_button.clip_text = level >= 7
	_model_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if level >= 7 else TextServer.OVERRUN_NO_TRIMMING
	_model_button.custom_minimum_size.x = AgentTheme.px(60) if level >= 7 else 0.0
	_model_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL if level >= 7 else Control.SIZE_FILL
	_mode_button.clip_text = level >= 8
	_mode_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if level >= 8 else TextServer.OVERRUN_NO_TRIMMING
	_mode_button.custom_minimum_size.x = AgentTheme.px(MODE_CLIPPED_MIN) if level >= 8 else 0.0
	_mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL if level >= 8 else Control.SIZE_FILL
	_spacer.visible = level < 7
	_refresh_mode_tooltip()
	_update_send_button()


func _retry_fit_later(msec: int) -> void:
	if _fit_retry_pending or not is_inside_tree():
		return
	_fit_retry_pending = true
	# Un método y no un lambda: si el composer se libera antes, la conexión se va con él.
	get_tree().create_timer(maxf(msec, 1) / 1000.0 + 0.02).timeout.connect(_on_fit_retry)


func _on_fit_retry() -> void:
	_fit_retry_pending = false
	_queue_fit()


## Ancho que tiene la fila de verdad: si el contenido del dock pide más que su MinSizeGuard, el
## guard lo deja más ancho y recorta el sobrante, que no se ve.
func _available_row_width() -> float:
	var width := _row.size.x
	var content: Node = self
	while content.get_parent() != null:
		var parent := content.get_parent()
		if _is_size_guard(parent):
			width -= maxf(0.0, (content as Control).size.x - (parent as Control).size.x)
			break
		content = parent
	return width


## Ancho mínimo de la fila en el nivel de compactación `level`, sin importar el nivel actual.
func _row_width(level: int) -> float:
	var hidden: Array[Control] = []
	if level >= 3:
		hidden.append(_meter)
	if level >= 4:
		hidden.append(_commands_button)
		hidden.append(_plan_button)
	if level >= 5:
		hidden.append(_mention_button)
	if level >= 6:
		hidden.append(_screenshot_button)
	# Los que se esconden al compactar cuentan aunque estén ocultos ahora; el modo, con botones (nivel
	# 0) o con el desplegable, cuenta una vez, en el lugar del desplegable.
	var compactable: Array[Control] = [_meter]
	if not _modes.is_empty():
		compactable.append(_mode_button)
	var width := 0.0
	var count := 0
	for child: Node in _row.get_children():
		var control := child as Control
		if control == _plan_button and not _plan_available:
			continue
		if control == null or control == _mode_strip or control in hidden or (not control.visible and not control in compactable and control != _plan_button):
			continue
		if control == _send_button:
			width += _send_width(level >= 2)
		elif control == _model_button:
			width += _model_width(level >= 7)
		elif control == _mode_button:
			width += _mode_strip.get_combined_minimum_size().x if level == 0 and _strip_usable() else _option_width(_mode_button, level >= 8, MODE_CLIPPED_MIN)
		else:
			width += control.get_combined_minimum_size().x
		count += 1
	return width + maxf(0, count - 1) * _row.get_theme_constant(&"separation")


## Ancho de Enviar/Detener con el texto completo o solo el símbolo (el bloqueo no se acorta). Parte
## del mínimo real del botón y cambia el ancho de su texto actual por el de `text`: sumar solo el texto
## y el stylebox daba 6 px menos que el botón (m12-52), y en ese margen la fila creía que entraba y
## ensanchaba el dock en vez de compactarse.
func _send_width(short: bool) -> float:
	var text := _lock_text
	if _is_busy():
		text = "■" if short else "■ " + I18n.t("Stop")
	elif _lock_text.is_empty():
		text = "➤" if short else I18n.t("Send") + " ➤"
	var font := _send_button.get_theme_font(&"font")
	var font_size := _send_button.get_theme_font_size(&"font_size")
	var current := font.get_string_size(_send_button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	return _send_button.get_minimum_size().x - current + font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x


## Ancho del selector de modelo con el nombre entero o cortado (sin importar cómo está ahora).
func _model_width(clipped: bool) -> float:
	return _option_width(_model_button, clipped, 60)


## Ancho de un selector con el texto entero o cortado con «…» (al menos `clipped_min` px sin escalar),
## sin importar cómo está ahora: con clip_text el texto no cuenta en su mínimo.
func _option_width(button: OptionButton, clipped: bool, clipped_min: float) -> float:
	var font := button.get_theme_font(&"font")
	var font_size := button.get_theme_font_size(&"font_size")
	var text_width := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var current := button.get_minimum_size().x
	var bare := current if button.clip_text else current - text_width
	return maxf(bare, AgentTheme.px(clipped_min)) if clipped else bare + text_width


func _size_guard() -> Control:
	var node := get_parent()
	while node != null:
		if _is_size_guard(node):
			return node as Control
		node = node.get_parent()
	return null


static func _is_size_guard(node: Node) -> bool:
	var script := node.get_script() as Script
	return script != null and script.resource_path.ends_with("/ui/min_size_guard.gd")


## Ancho mínimo que pide `label` con `widest` como texto (con su estilo y su fuente), para que un texto
## que cambia solo no corra la fila (m12-53). Deja el texto como estaba.
static func reserved_width(label: Label, widest: String) -> float:
	var text := label.text
	var reserved := label.custom_minimum_size.x
	label.custom_minimum_size.x = 0.0
	label.text = widest
	var width := ceilf(label.get_minimum_size().x)
	label.text = text
	label.custom_minimum_size.x = reserved
	return width


static func _short_number(value: int) -> String:
	if value >= 1000000:
		var millions := ("%.1fM" % (value / 1000000.0)).replace(".0M", "M")
		return millions.replace(".", ",") if I18n.locale() == "es" else millions
	if value >= 1000:
		return "%dk" % int(round(value / 1000.0))
	return str(value)
