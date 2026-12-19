@tool
extends ScrollContainer
## Lista de mensajes del dock. Lee las entradas del SessionModel al conectarse (pull) y después
## escucha sus señales (push). Para sesiones largas mantiene un máximo de vistas vivas (las viejas
## se cargan bajo demanda con "Mostrar anteriores") y refresca cada vista a lo sumo una vez por frame.

## Acción de una entrada (ver EntryView.action_requested).
signal action_requested(action: String, payload: Variant)
## «Mostrar anteriores» sin entradas ocultas en memoria: hay que leerlas del historial (m7-55).
signal older_requested

const SessionModel := preload("../../session/session_model.gd")
const ChatEntry := preload("../../session/chat_entry.gd")
const ToolCall := preload("../../session/tool_call.gd")
const I18n := preload("res://addons/anvil_mcp/common/core/i18n.gd")
const AgentTheme := preload("../agent_theme.gd")
const MarkdownBBCode := preload("../markdown/markdown_bbcode.gd")
const EntryView := preload("entries/entry_view.gd")
const UserMessageView := preload("entries/user_message_view.gd")
const AgentMessageView := preload("entries/agent_message_view.gd")
const NoticeView := preload("entries/notice_view.gd")
const ToolGroupView := preload("entries/tool_group_view.gd")
const PlanView := preload("entries/plan_view.gd")
const PermissionView := preload("entries/permission_view.gd")
const PlanApprovalView := preload("entries/plan_approval_view.gd")
const ElicitationView := preload("entries/elicitation_view.gd")

## Vistas vivas como máximo; las más viejas se descartan (siguen en el modelo).
const MAX_VIEWS := 250
## Entradas que agrega cada "Mostrar anteriores".
const SHOW_OLDER_STEP := 50
## Entradas ocultas que quedan en memoria al terminar un turno; las anteriores se sueltan y se vuelven a
## leer del historial si hacen falta (m7-55).
const HIDDEN_KEEP := 150
## Tiempo de un frame para armar vistas nuevas; el resto queda para el siguiente.
const BUILD_BUDGET_USEC := 8000
## Distancia al fondo (px) dentro de la cual se sigue el streaming automáticamente.
const STICK_THRESHOLD := 48.0
## Las vistas que quedan más de CULL_PAGES pantallas por encima del scroll se ocultan y un espaciador
## ocupa su alto (m7-64): mostrar el dock (cambiar de pestaña) acomoda solo las de cerca. Vuelven
## cuando el scroll se acerca a menos de UNCULL_PAGES.
const CULL_PAGES := 2.0
const UNCULL_PAGES := 1.0

## Callable(entry: ChatEntry) -> EntryView para tipos que arma otro módulo (p. ej. permisos, M2).
var extra_view_factory: Callable
## Barra fija sobre el composer: el permiso pendiente va ahí y vuelve a su lugar al resolverse.
var sticky_slot: Container

var _model: SessionModel
var _accent: Color
var _markdown := MarkdownBBCode.new()
var _list: VBoxContainer
var _show_older: Button
var _views: Dictionary = {}  # entry id -> EntryView
var _order: Array[int] = []
var _hidden_count: int = 0
## Máximo actual: MAX_VIEWS más lo que el usuario pidió ver con "Mostrar anteriores".
var _limit: int = MAX_VIEWS
var _pending_refresh: Dictionary = {}  # entry id -> ChatEntry
## Entradas nuevas que todavía no tienen vista (se arman por tandas en _build_pending).
var _pending_add: Array[ChatEntry] = []
var _stick_to_bottom: bool = true
var _scroll_pending: bool = false
## Ocupa el alto de las vistas ocultas por estar lejos arriba; va justo después de «Mostrar anteriores».
var _spacer: Control
var _culled: Dictionary = {}  # entry id -> alto (con la separación) al ocultarla, de arriba abajo
var _culled_height: float = 0.0
var _cull_width: float = -1.0
## Después de mostrar todas, las posiciones valen recién cuando la lista se reacomoda.
var _cull_after_frame: int = 0


func setup(model: SessionModel, accent: Color) -> void:
	_model = model
	set_accent(accent)


func set_accent(accent: Color) -> void:
	_accent = accent
	_markdown.code_color = AgentTheme.color_hex(accent)
	_markdown.muted_color = "#8a8f98"
	_markdown.code_bg_color = "#" + Color(0, 0, 0, 0.25).to_html(true)
	_markdown.highlighter.use_editor_colors()


func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, AgentTheme.px(6))
	add_child(margin)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", AgentTheme.px(10))
	margin.add_child(_list)
	_show_older = Button.new()
	_show_older.flat = true
	_show_older.add_theme_color_override(&"font_color", AgentTheme.MUTED)
	_show_older.visible = false
	_show_older.pressed.connect(show_older)
	_list.add_child(_show_older)
	_spacer = Control.new()
	_spacer.visible = false
	_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.add_child(_spacer)
	_list.resized.connect(_on_list_resized)
	get_v_scroll_bar().value_changed.connect(_on_scrolled)
	get_v_scroll_bar().changed.connect(_on_scroll_range_changed)
	if _model:
		_model.entry_added.connect(_add_view)
		_model.entry_updated.connect(_refresh_view)
		_model.entry_removed.connect(_remove_view)
		_model.entries_cleared.connect(_clear)
		_model.tool_call_changed.connect(_on_tool_call_changed)
		_model.entries_dropped.connect(_on_entries_dropped)
		_model.entries_prepended.connect(_on_entries_prepended)
		_model.turn_finished.connect(_on_turn_finished)
		for entry: ChatEntry in _model.entries():
			_add_view(entry)


func entry_count() -> int:
	return _views.size()


## Hay entradas esperando su vista (ráfaga en curso).
func is_building() -> bool:
	return not _pending_add.is_empty()


func hidden_count() -> int:
	return _hidden_count


## Las vistas se arman por tandas con un presupuesto por frame. Si en una ráfaga llegan más
## entradas que el tope, las que quedarían ocultas ni se arman.
func _add_view(entry: ChatEntry) -> void:
	if _pending_add.is_empty():
		_build_pending.call_deferred()
	_pending_add.append(entry)


func _build_pending() -> void:
	if not is_inside_tree():
		if not tree_entered.is_connected(_build_pending):
			tree_entered.connect(_build_pending, CONNECT_ONE_SHOT)
		return
	var overflow := _pending_add.size() - _limit
	if overflow > 0:
		_hidden_count += overflow
		_pending_add = _pending_add.slice(overflow)
		# Las vistas que había ya quedan más viejas que todo lo pendiente.
		while not _order.is_empty():
			_drop_oldest()
	var started := Time.get_ticks_usec()
	while not _pending_add.is_empty():
		var entry: ChatEntry = _pending_add.pop_front()
		var view := _make_view(entry)
		if view:
			_track(entry, view)
			_order.append(entry.id)
			_list.add_child(view)
			_place(entry, view)
		if Time.get_ticks_usec() - started > BUILD_BUDGET_USEC:
			break
	_trim()
	_request_scroll()
	if not _pending_add.is_empty() and not get_tree().process_frame.is_connected(_build_pending):
		get_tree().process_frame.connect(_build_pending, CONNECT_ONE_SHOT)


func _track(entry: ChatEntry, view: EntryView) -> void:
	view.action_requested.connect(func(action: String, payload: Variant) -> void: action_requested.emit(action, payload))
	_views[entry.id] = view


## "Mostrar anteriores": vuelve a armar las SHOW_OLDER_STEP entradas previas a la primera visible.
func show_older() -> void:
	if _hidden_count <= 0 and _model and _model.has_older():
		older_requested.emit()
		return
	if _hidden_count <= 0 or _order.is_empty():
		return
	var entries := _model.entries()
	var first := -1
	for i in entries.size():
		if entries[i].id == _order[0]:
			first = i
			break
	if first <= 0:
		return
	_uncull_all()
	var start := maxi(0, first - SHOW_OLDER_STEP)
	var position := 2  # después del botón y el espaciador
	var added := 0
	for i in range(start, first):
		var view := _make_view(entries[i])
		if view == null:
			continue
		_track(entries[i], view)
		_order.insert(added, entries[i].id)
		_list.add_child(view)
		_list.move_child(view, position + added)
		added += 1
	_hidden_count = maxi(0, _hidden_count - (first - start))
	_limit += first - start
	_stick_to_bottom = false
	_update_show_older()


func _make_view(entry: ChatEntry) -> EntryView:
	var view: EntryView
	match entry.kind:
		ChatEntry.EntryKind.USER:
			view = UserMessageView.new()
		ChatEntry.EntryKind.AGENT, ChatEntry.EntryKind.THOUGHT:
			view = AgentMessageView.new()
		ChatEntry.EntryKind.NOTICE:
			view = NoticeView.new()
		ChatEntry.EntryKind.TOOL_GROUP:
			var group := ToolGroupView.new()
			group.tool_call_lookup = _model.tool_call
			view = group
		ChatEntry.EntryKind.PLAN:
			view = PlanView.new()
		ChatEntry.EntryKind.PERMISSION when entry.permission and entry.permission.is_plan():
			view = PlanApprovalView.new()
		ChatEntry.EntryKind.PERMISSION:
			var permission := PermissionView.new()
			permission.tool_call_lookup = _model.tool_call
			view = permission
		ChatEntry.EntryKind.ELICITATION:
			view = ElicitationView.new()
		_:
			if extra_view_factory.is_valid():
				view = extra_view_factory.call(entry)
	if view:
		view.setup(entry, _accent, _markdown)
	return view


## Los updates llegan en ráfagas (muchos por frame): cada vista se refresca una sola vez por frame.
func _refresh_view(entry: ChatEntry) -> void:
	if not _views.has(entry.id):
		return
	if _pending_refresh.is_empty():
		_flush_refreshes.call_deferred()
	_pending_refresh[entry.id] = entry


func _flush_refreshes() -> void:
	var pending := _pending_refresh
	_pending_refresh = {}  # lo que se encole mientras tanto va a la próxima tanda
	for id: int in pending:
		var view: EntryView = _views.get(id)
		if is_instance_valid(view) and view.is_node_ready():
			view.refresh()
			_place(pending[id], view)
	_request_scroll()


## Un permiso pendiente va a `sticky_slot`; resuelto, vuelve a la lista en su orden.
func _place(entry: ChatEntry, view: EntryView) -> void:
	if sticky_slot == null or entry.kind != ChatEntry.EntryKind.PERMISSION:
		return
	var target: Container = sticky_slot if entry.permission.is_pending() else _list
	if view.get_parent() == target:
		return
	if _culled.has(entry.id):
		_uncull_all()
	view.get_parent().remove_child(view)
	target.add_child(view)
	if target == _list:
		var index := 2  # después de «Mostrar anteriores» y el espaciador
		for id: int in _order:
			if id == entry.id:
				break
			if (_views.get(id) as Node).get_parent() == _list:
				index += 1
		_list.move_child(view, index)


func _on_tool_call_changed(_call: ToolCall, group: ChatEntry) -> void:
	if group:
		_refresh_view(group)


func _remove_view(entry: ChatEntry) -> void:
	_pending_add.erase(entry)
	var view: EntryView = _views.get(entry.id)
	_pending_refresh.erase(entry.id)
	if view:
		_forget_culled(entry.id)
		_views.erase(entry.id)
		_order.erase(entry.id)
		view.queue_free()


func _clear() -> void:
	for id: int in _views:
		(_views[id] as Node).queue_free()
	_views.clear()
	_order.clear()
	_culled.clear()
	_culled_height = 0.0
	_update_spacer()
	_pending_refresh.clear()
	_pending_add.clear()
	_hidden_count = 0
	_limit = MAX_VIEWS
	_update_show_older()
	_stick_to_bottom = true


func _trim() -> void:
	while _order.size() > _limit:
		_drop_oldest()
	_update_show_older()


func _drop_oldest() -> void:
	var id: int = _order.pop_front()
	var view: EntryView = _views.get(id)
	_forget_culled(id)
	_views.erase(id)
	_pending_refresh.erase(id)
	if view:
		view.queue_free()
	_hidden_count += 1


func _update_show_older() -> void:
	var older := _model != null and _model.has_older()
	_show_older.visible = _hidden_count > 0 or older
	if _hidden_count > 0:
		_show_older.text = I18n.t("Show %d earlier (%d hidden)") % [mini(SHOW_OLDER_STEP, _hidden_count), _hidden_count]
	else:
		_show_older.text = I18n.t("Show earlier messages")


## Al terminar un turno, lo oculto que sobra se suelta del modelo (vuelve del historial si se pide).
func _on_turn_finished(_reason: String) -> void:
	if _model and not _model.replaying and _hidden_count > HIDDEN_KEEP:
		_model.drop_front(_hidden_count - HIDDEN_KEEP)


## Solo se sueltan entradas ocultas: no tienen vista.
func _on_entries_dropped(count: int) -> void:
	_hidden_count = maxi(0, _hidden_count - count)
	_update_show_older()


## Lo que volvió del historial queda oculto encima de lo visible, y se muestra la primera tanda.
func _on_entries_prepended(entries: Array[ChatEntry]) -> void:
	_hidden_count += entries.size()
	if _order.is_empty():
		for entry: ChatEntry in entries:
			_add_view(entry)
		_hidden_count -= entries.size()
		return
	show_older()


func _on_scrolled(value: float) -> void:
	var bar := get_v_scroll_bar()
	_stick_to_bottom = value >= bar.max_value - bar.page - STICK_THRESHOLD
	_update_culling()


func _on_scroll_range_changed() -> void:
	if _stick_to_bottom:
		_request_scroll()
	_update_culling()


# --- vistas lejos arriba (m7-64) -----------------------------------------------------------------

## Oculta las vistas que siguen al bloque ya oculto mientras queden lejos arriba, o devuelve las
## últimas del bloque si el scroll se acercó. Las posiciones son las del último acomodo de la lista.
func _update_culling() -> void:
	# Mientras se arman vistas la lista todavía cambia de ancho (aparece la barra de scroll).
	if not is_visible_in_tree() or _list == null or is_building() or Engine.get_process_frames() <= _cull_after_frame:
		return
	var separation := float(_list.get_theme_constant(&"separation"))
	var hide_above := scroll_vertical - size.y * CULL_PAGES
	var show_above := scroll_vertical - size.y * UNCULL_PAGES
	var changed := false
	# Devolver: el fondo del espaciador entró en la zona cercana.
	while not _culled.is_empty() and _spacer.position.y + _culled_height > show_above:
		var id: int = _culled.keys().back()
		_culled_height -= float(_culled[id])
		_culled.erase(id)
		var view: Control = _views.get(id)
		if is_instance_valid(view):
			view.visible = true
		changed = true
	if not changed:
		# Ocultar: la siguiente vista después del bloque termina por encima de hide_above.
		for i in range(_culled.size(), _order.size()):
			var view: Control = _views.get(_order[i])
			if not is_instance_valid(view) or view.get_parent() != _list or not view.visible:
				break
			if view.position.y + view.size.y >= hide_above:
				break
			_culled[_order[i]] = view.size.y + separation
			_culled_height += view.size.y + separation
			view.visible = false
			changed = true
	if changed:
		_update_spacer()


## spacer + separación ocupa lo mismo que las vistas ocultas con sus separaciones.
func _update_spacer() -> void:
	if _spacer == null:
		return
	var separation := float(_list.get_theme_constant(&"separation"))
	_spacer.visible = not _culled.is_empty()
	_spacer.custom_minimum_size.y = maxf(0.0, _culled_height - separation)


func _uncull_all() -> void:
	for id: int in _culled:
		var view: Control = _views.get(id)
		if is_instance_valid(view):
			view.visible = true
	_culled.clear()
	_culled_height = 0.0
	_update_spacer()
	_cull_after_frame = Engine.get_process_frames() + 1
	if is_inside_tree():
		get_tree().create_timer(0.1).timeout.connect(_update_culling)


func _forget_culled(id: int) -> void:
	if _culled.has(id):
		_culled_height -= float(_culled[id])
		_culled.erase(id)
		_update_spacer()


## Con otro ancho las ocultas cambian de alto: se muestran todas y se vuelve a calcular.
func _on_list_resized() -> void:
	if is_equal_approx(_list.size.x, _cull_width):
		return
	_cull_width = _list.size.x
	_uncull_all()


func _request_scroll() -> void:
	if not _stick_to_bottom or _scroll_pending:
		return
	_scroll_pending = true
	_scroll_to_bottom.call_deferred()


func _scroll_to_bottom() -> void:
	_scroll_pending = false
	var bar := get_v_scroll_bar()
	scroll_vertical = int(bar.max_value)
	_stick_to_bottom = true


## Lleva la lista hasta el tool call `id`: abre su grupo y, si es un subagente, sus herramientas.
## false si su grupo no tiene vista (todavía no se armó o quedó entre las anteriores).
func reveal_tool_call(id: String) -> bool:
	var group := _model.group_of_call(id) if _model else null
	var view: EntryView = _views.get(group.id) if group else null
	if view == null or not view.has_method(&"reveal"):
		return false
	_uncull_all()
	var target: Control = view.reveal(id)
	_stick_to_bottom = false
	_scroll_into_view(target if target else view)
	return true


## Los contenedores reacomodan en el frame siguiente: recién ahí la fila tiene su posición.
func _scroll_into_view(target: Control) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(target) and target.is_inside_tree():
		ensure_control_visible(target)
		_stick_to_bottom = false
