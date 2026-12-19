extends "test_case.gd"
## Indicador de cuota de la fila del composer: tooltip sin datos, con las dos ventanas y con el
## límite; color por umbral.

const QuotaMonitor := preload("res://addons/forge_agent/core/quota_monitor.gd")
const QuotaRing := preload("res://addons/forge_agent/ui/dock/quota_ring.gd")
const AgentLog := preload("res://addons/anvil_mcp/common/core/agent_log.gd")
const AgentTheme := preload("res://addons/forge_agent/ui/agent_theme.gd")

const NOW := 1792560000


func _update(five_hour: float, seven_day: float) -> Dictionary:
	return {"sessionUpdate": "usage_update", "used": 1000, "size": 200000, "_meta": {"_claude/rateLimit": {
		"status": "allowed", "rateLimitType": "five_hour", "resetsAt": float(NOW + 3600), "isUsingOverage": false,
		"unifiedWindows": {"five_hour": {"utilization": five_hour, "resetsAt": float(NOW + 3600)}, "seven_day": {"utilization": seven_day, "resetsAt": float(NOW + 5 * 86400)}}}}}


func test_tooltip_and_colors() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var monitor := QuotaMonitor.new()
	monitor.setup(AgentLog.new())
	monitor.now_provider = func() -> int: return NOW
	var ring := QuotaRing.new()
	ring.setup(monitor, Color.ORANGE)
	tree.root.add_child(ring)
	await tree.process_frame
	assert_true(ring.hint_text.contains("when the session opens"), "sin datos explica por qué: " + ring.hint_text)
	assert_true(ring.custom_minimum_size.x > 0.0, "tiene tamaño aunque no haya datos")
	monitor.observe_update(_update(0.36, 0.84))
	assert_eq(ring.hint_text, "Plan quota\nRing: Week 16 % left · resets in 5 days\nWindow 64 % left · resets in 1 h", "el anillo es la semana, la más llena")
	assert_eq(ring.color_for(0.36), Color.ORANGE, "debajo del aviso: acento")
	assert_eq(ring.color_for(0.84), AgentTheme.WARNING, "sobre el aviso: amarillo")
	assert_eq(ring.color_for(1.0), AgentTheme.ERROR, "lleno: rojo")
	monitor.observe_prompt_error({"code": -32603, "message": "rate limited", "data": {"errorKind": "rate_limit"}})
	assert_true(ring.hint_text.contains("Plan limit reached"), "con el límite: " + ring.hint_text)
	ring.queue_free()


func test_hint_rows_are_bars() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var monitor := QuotaMonitor.new()
	monitor.setup(AgentLog.new())
	monitor.now_provider = func() -> int: return NOW
	var ring := QuotaRing.new()
	ring.setup(monitor, Color.ORANGE)
	tree.root.add_child(ring)
	await tree.process_frame
	ring.set_context(50000, 200000)
	monitor.observe_update(_update(0.36, 0.84))
	var rows: Array[Dictionary] = ring.hint_rows()
	var bars := rows.filter(func(row: Dictionary) -> bool: return row.kind == "bar")
	assert_eq(bars.size(), 3, "contexto y las dos ventanas: %s" % [rows])
	assert_eq(bars[0].label, "Context", "el contexto primero")
	assert_eq(bars[0].value, 0.25, "contexto 50k de 200k")
	assert_eq(bars[0].detail, "50k / 200k · 25 %", "detalle del contexto")
	assert_eq(bars[1].label, "Window", "la ventana no es el anillo")
	assert_eq(bars[1].value, 0.36, "la barra se llena con lo gastado")
	assert_eq(bars[1].detail, "64 % left · resets in 1 h", "lo que queda y el reinicio")
	assert_eq(bars[1].color, Color.ORANGE, "color del anillo")
	assert_eq(bars[2].color, AgentTheme.WARNING, "semana sobre el aviso: amarillo")
	assert_eq(bars[2].label, "Week · ring", "el anillo muestra la más llena")
	assert_eq(ring.ring_window(), QuotaMonitor.WINDOW_WEEKLY, "la semana al 84 % le gana a la ventana al 36 %")
	ring.call(&"_show_hint")
	assert_true(ring.is_hint_visible(), "el panel se abre")
	var panel: Control = ring.get(&"_hint_panel")
	assert_eq(panel.find_children("Bar", "ProgressBar", true, false).size(), 3, "una barra por fila")
	var style := panel.get_theme_stylebox(&"panel")
	assert_true(style.content_margin_left >= AgentTheme.px(QuotaRing.HINT_MARGIN_X_PX) and style.content_margin_top >= AgentTheme.px(QuotaRing.HINT_MARGIN_Y_PX), "con margen: el contenido no queda pegado al borde")
	ring.queue_free()


## Un aviso por ventana al pasar el umbral, una vez por ciclo (hasta que cambia su reinicio).
func test_window_notices() -> void:
	var dock: Control = preload("res://addons/forge_agent/ui/dock/agent_dock.gd").new()
	var model := preload("res://addons/forge_agent/session/session_model.gd").new()
	var controller := preload("res://addons/forge_agent/session/session_controller.gd").new()
	controller.quota = QuotaMonitor.new()
	controller.quota.setup(AgentLog.new())
	controller.quota.now_provider = func() -> int: return NOW
	dock.set(&"_model", model)
	dock.set(&"_controller", controller)
	var texts := func() -> Array: return model.entries().map(func(entry: Variant) -> String: return entry.text)
	controller.quota.observe_update(_update(0.36, 0.5))
	dock.call(&"_warn_quota_windows")
	assert_eq(texts.call(), [], "debajo del aviso: nada")
	controller.quota.observe_update(_update(0.36, 0.84))
	dock.call(&"_warn_quota_windows")
	controller.quota.observe_update(_update(0.9, 0.86))
	dock.call(&"_warn_quota_windows")
	dock.call(&"_warn_quota_windows")
	assert_eq(texts.call(), ["Plan quota: Week 16 % left · resets in 5 days", "Plan quota: Window 10 % left · resets in 1 h"], "uno por ventana, sin repetir")
	# El /usage del CLI da el reinicio al minuto y los turnos al segundo: es el mismo ciclo.
	controller.quota.observe_windows({"five_hour": {"utilization": 0.92, "resets_at": NOW + 3600 - 37}, "seven_day": {"utilization": 0.87, "resets_at": NOW + 5 * 86400 + 20}}, "")
	dock.call(&"_warn_quota_windows")
	assert_eq(texts.call().size(), 2, "segundos de diferencia no repiten el aviso")
	controller.quota.observe_windows({"five_hour": {"utilization": 0.8, "resets_at": NOW + 3600 + 5 * 3600}}, "")
	dock.call(&"_warn_quota_windows")
	assert_eq(texts.call().size(), 3, "la ventana siguiente vuelve a avisar")
	dock.free()


func test_click_requests_refresh() -> void:
	var quota := QuotaMonitor.new()
	quota.setup(AgentLog.new())
	var ring := QuotaRing.new()
	ring.setup(quota, Color.ORANGE)
	var hits := [0]
	ring.refresh_requested.connect(func() -> void: hits[0] += 1)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	ring._gui_input(click)
	assert_eq(hits[0], 1, "clic izquierdo pide refrescar la cuota")
	var rows := ring.hint_rows()
	assert_true(rows.any(func(row: Dictionary) -> bool: return "refresh" in str(row.get("text", "")).to_lower()), "el panel indica cómo actualizar")
	ring.free()
