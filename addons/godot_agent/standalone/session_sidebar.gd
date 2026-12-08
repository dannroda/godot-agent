extends PanelContainer
## Las sesiones de la app aparte en una lista a la izquierda (m21-04), en vez de la fila de pestañas:
## cada una con su nombre, su agente y cuenta, su modo y su estado. Es otra vista de SessionTabs, que
## sigue mandando (cuál está activa, nombres, cerrar); el dock del editor sigue con pestañas.

signal new_requested
signal close_requested(id: String)
## Ver lo que cambiaron juntas las sesiones abiertas de una cuenta (m11-96).
signal account_changes_requested(ids: PackedStringArray)

const AgentTheme := preload("../ui/agent_theme.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const QuotaMonitor := preload("../core/quota_monitor.gd")
const SessionTabs := preload("../ui/dock/session_tabs.gd")

const WIDTH := 250
const IDLE_COLOR := Color("#8a93a0")

## `(id) -> {agent, mode}`: lo que la barra no sabe de la sesión (perfil del agente y nombre del modo).
var describe: Callable
## `() -> Array`: las cuentas con cuota anotada o sesiones abiertas, `{label, used (0..1, -1 sin dato),
## limited, text, sessions (ids abiertos), changed (alguna cambió archivos), cost (suma, o "")}`.
var accounts: Callable

var _tabs: SessionTabs
var _list: VBoxContainer
var _accounts_box: VBoxContainer
var _accounts_card: PanelContainer
var _count: Label
## id → {status, at}: desde cuándo cada sesión está en su estado (m21-20).
var _since: Dictionary = {}
var _refresh_queued := false


func setup(tabs: SessionTabs) -> void:
	_tabs = tabs
	_tabs.sessions_changed.connect(refresh)
	custom_minimum_size.x = AgentTheme.px(WIDTH)
	add_theme_stylebox_override(&"panel", AgentTheme.edged(AgentTheme.dark_color(), AgentTheme.APP_BORDER, 0, 0, 1, 0, 12.0))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", AgentTheme.px(6))
	add_child(column)
	var title_row := HBoxContainer.new()
	var title := AgentTheme.caption(I18n.t("Sessions"))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_count = Label.new()
	_count.name = "OpenCount"
	_count.add_theme_font_size_override(&"font_size", AgentTheme.px(12))
	_count.modulate = Color(1, 1, 1, 0.55)
	title_row.add_child(_count)
	column.add_child(title_row)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", AgentTheme.px(4))
	scroll.add_child(_list)
	var add := Button.new()
	add.name = "NewSessionButton"
	add.text = "+ " + I18n.t("New session")
	add.custom_minimum_size.y = AgentTheme.px(40)
	# Sin fondo y con borde punteado, como en el diseño (m21-18): StyleBoxFlat no hace punteados, se dibuja.
	add.add_theme_stylebox_override(&"normal", AgentTheme.panel(Color.TRANSPARENT, Color.TRANSPARENT, 10.0, 6.0))
	add.add_theme_stylebox_override(&"hover", AgentTheme.panel(Color(1, 1, 1, 0.05), Color.TRANSPARENT, 10.0, 6.0))
	add.add_theme_stylebox_override(&"pressed", AgentTheme.panel(Color(1, 1, 1, 0.08), Color.TRANSPARENT, 10.0, 6.0))
	add.draw.connect(func() -> void: draw_dashed_border(add, Color(1, 1, 1, 0.28)))
	add.pressed.connect(func() -> void: new_requested.emit())
	column.add_child(add)
	_accounts_card = PanelContainer.new()
	_accounts_card.add_theme_stylebox_override(&"panel", AgentTheme.panel(Color(1, 1, 1, 0.03), AgentTheme.APP_BORDER, 10.0, 12.0))
	column.add_child(_accounts_card)
	var tick := Timer.new()
	tick.wait_time = 30.0
	tick.autostart = true
	tick.timeout.connect(refresh)
	add_child(tick)
	_accounts_box = VBoxContainer.new()
	_accounts_box.name = "Accounts"
	_accounts_box.add_theme_constant_override(&"separation", AgentTheme.px(4))
	_accounts_card.add_child(_accounts_box)
	refresh()


## Un borde punteado alrededor de `control`, con las esquinas en cuarto de círculo.
static func draw_dashed_border(control: Control, color: Color) -> void:
	var radius := float(AgentTheme.px(10))
	var dash := float(AgentTheme.px(5))
	var inset := 0.5
	var r := Rect2(Vector2.ONE * inset, control.size - Vector2.ONE * inset * 2.0)
	var width := float(maxi(1, AgentTheme.px(1)))
	for line: Array in [
			[Vector2(r.position.x + radius, r.position.y), Vector2(r.end.x - radius, r.position.y)],
			[Vector2(r.position.x + radius, r.end.y), Vector2(r.end.x - radius, r.end.y)],
			[Vector2(r.position.x, r.position.y + radius), Vector2(r.position.x, r.end.y - radius)],
			[Vector2(r.end.x, r.position.y + radius), Vector2(r.end.x, r.end.y - radius)]]:
		control.draw_dashed_line(line[0], line[1], color, width, dash)
	for corner: Array in [
			[Vector2(r.position.x + radius, r.position.y + radius), PI], [Vector2(r.end.x - radius, r.position.y + radius), PI * 1.5],
			[Vector2(r.end.x - radius, r.end.y - radius), 0.0], [Vector2(r.position.x + radius, r.end.y - radius), PI * 0.5]]:
		control.draw_arc(corner[0], radius, corner[1], corner[1] + PI * 0.5, 8, color, width, true)


## Se arma de nuevo en el próximo frame: un turno cambia el estado varias veces seguidas.
func refresh() -> void:
	if _refresh_queued or _list == null:
		return
	_refresh_queued = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_refresh_queued = false
	for child: Node in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	for id: String in _since.keys():
		if not id in _tabs.ids():
			_since.erase(id)  # una sesión cerrada
	for id: String in _tabs.ids():
		_list.add_child(_row(id))
	var open := _tabs.ids().size()
	_count.text = I18n.t("1 open") if open == 1 else I18n.t("%d open") % open
	_fill_accounts()


## La cuota de cada cuenta que se usó (m21-04): la última anotada, compartida por todas las sesiones.
func _fill_accounts() -> void:
	for child: Node in _accounts_box.get_children():
		_accounts_box.remove_child(child)
		child.queue_free()
	var known: Array = accounts.call() if accounts.is_valid() else []
	_accounts_card.visible = not known.is_empty()
	if known.is_empty():
		return
	_accounts_box.add_child(AgentTheme.caption(I18n.t("Accounts")))
	for account: Dictionary in known:
		var line := HBoxContainer.new()
		line.add_child(_label(str(account.label), 1.0, true))
		var ids: PackedStringArray = account.get("sessions", PackedStringArray())
		if not str(account.get("cost", "")).is_empty():
			line.add_child(_label(str(account.cost), 0.65))
		if account.get("changed", false):
			var changes := Button.new()
			changes.flat = true
			changes.text = I18n.t("Changes")
			changes.tooltip_text = I18n.t("What the open sessions of this account changed together (%d)") % ids.size()
			changes.pressed.connect(func() -> void: account_changes_requested.emit(ids))
			line.add_child(changes)
		# Solo el porcentaje, como en el diseño; el texto entero queda en el tooltip de la barra.
		var used := float(account.used)
		var amount := _label(I18n.t("Limited") if account.limited else (QuotaMonitor.left_text(used) if used >= 0.0 else "—"), 0.65)
		amount.clip_text = false
		amount.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING  # cortando, no pide ancho y no se ve
		line.add_child(amount)
		_accounts_box.add_child(line)
		if float(account.used) < 0.0 and not account.limited and str(account.text).is_empty():
			continue  # sin cuota: solo la línea
		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.custom_minimum_size.y = AgentTheme.px(4)
		bar.max_value = 1.0
		bar.value = 0.0 if account.limited else 1.0 - clampf(float(account.used), 0.0, 1.0)  # lo que queda
		var fill := _tabs.accent if account.limited or float(account.used) >= 0.8 else SessionTabs.BUSY_COLOR
		bar.add_theme_stylebox_override(&"background", AgentTheme.panel(Color(1, 1, 1, 0.1), Color.TRANSPARENT, 2.0, 0.0))
		bar.add_theme_stylebox_override(&"fill", AgentTheme.panel(fill, Color.TRANSPARENT, 2.0, 0.0))
		bar.tooltip_text = "%s: %s" % [account.label, account.text]
		_accounts_box.add_child(bar)


func _row(id: String) -> Control:
	var state := _tabs.state_of(id)
	var info: Dictionary = describe.call(id) if describe.is_valid() else {}
	var active := id == _tabs.active_id()
	var row := Button.new()
	row.name = "Session_" + id
	row.toggle_mode = true
	row.button_pressed = active
	row.tooltip_text = I18n.t("Double-click to rename")
	var bg := Color(1, 1, 1, 0.08) if active else Color.TRANSPARENT
	var border := Color(1, 1, 1, 0.18) if active else Color.TRANSPARENT
	for style: StringName in [&"normal", &"pressed", &"focus"]:
		row.add_theme_stylebox_override(style, AgentTheme.panel(bg, border, 8.0, 8.0))
	row.add_theme_stylebox_override(&"hover", AgentTheme.panel(Color(1, 1, 1, 0.12), border, 8.0, 8.0))
	row.add_theme_stylebox_override(&"hover_pressed", AgentTheme.panel(Color(1, 1, 1, 0.12), border, 8.0, 8.0))
	row.pressed.connect(func() -> void: _tabs.select(id))
	row.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click and click.double_click and click.button_index == MOUSE_BUTTON_LEFT:
			_tabs.start_rename(id, row))
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, AgentTheme.px(10))
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, AgentTheme.px(6))
	row.add_child(margin)
	# Un botón no cuenta el alto de sus hijos: toma el de su contenido.
	margin.minimum_size_changed.connect(func() -> void: row.custom_minimum_size.y = margin.get_combined_minimum_size().y)
	var lines := VBoxContainer.new()
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.add_theme_constant_override(&"separation", 0)
	margin.add_child(lines)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.add_child(top)
	var status := _status(state)
	var dot := TextureRect.new()
	dot.texture = AgentTheme.dot(status.color)
	dot.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(dot)
	var name_label := _label(("⚠ " if state.waiting else "") + str(state.label), 1.0, true)
	name_label.add_theme_font_size_override(&"font_size", AgentTheme.px(15))
	top.add_child(name_label)
	if not str(info.get("mode", "")).is_empty():
		var mode := AgentTheme.badge(str(info.mode))
		mode.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(mode)
	if state.closable:
		var close := Button.new()
		close.flat = true
		close.text = "×"
		close.tooltip_text = I18n.t("Close session")
		close.focus_mode = Control.FOCUS_NONE
		close.pressed.connect(func() -> void: close_requested.emit(id))
		top.add_child(close)
	var agent := _label(str(info.get("agent", "")), 0.65)
	agent.add_theme_font_size_override(&"font_size", AgentTheme.px(13))
	lines.add_child(agent)
	var elapsed := _elapsed(id, status.text)
	var status_label := _label((status.text.trim_suffix("…") if not elapsed.is_empty() else status.text) + elapsed, 1.0)
	status_label.add_theme_font_size_override(&"font_size", AgentTheme.px(13))
	status_label.add_theme_color_override(&"font_color", status.color if status.color != IDLE_COLOR else Color(AgentTheme.font_color(), 0.65))
	lines.add_child(status_label)
	return row


## Hace cuánto (m21-20): desde cuándo trabaja, o hace cuánto quedó así. Vacío en el primer minuto
## y si nunca arrancó.
func _elapsed(id: String, status_text: String) -> String:
	var now := Time.get_unix_time_from_system()
	var seen: Dictionary = _since.get(id, {})
	if seen.get("status", "") != status_text:
		seen = {"status": status_text, "at": now}
		_since[id] = seen
	var minutes := int((now - float(seen.at)) / 60.0)
	if minutes < 1 or status_text == I18n.t("Not started"):
		return ""
	var amount := (I18n.t("%d min") % minutes) if minutes < 60 else (I18n.t("%d h") % (minutes / 60))
	return " · " + (amount if status_text == I18n.t("Working…") else I18n.t("%s ago") % amount)


## El texto y el color del estado: te espera, trabajando, turno sin mirar, lista o sin empezar.
func _status(state: Dictionary) -> Dictionary:
	if state.waiting:
		return {"text": I18n.t("Waiting for you"), "color": _tabs.accent}
	if state.busy:
		return {"text": I18n.t("Working…"), "color": SessionTabs.BUSY_COLOR}
	if state.unread:
		return {"text": I18n.t("Finished a turn"), "color": SessionTabs.UNREAD_COLOR}
	var model: Object = state.model
	var started := model != null and int(model.get(&"state")) != 0  # SessionState.DISCONNECTED
	return {"text": I18n.t("Ready") if started else I18n.t("Not started"), "color": IDLE_COLOR}


func _label(text: String, alpha: float, expand := false) -> Label:
	var label := Label.new()
	label.text = text
	label.modulate = Color(1, 1, 1, alpha)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label
