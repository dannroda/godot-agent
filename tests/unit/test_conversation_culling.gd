extends "test_case.gd"
## ConversationView oculta las vistas lejos arriba del scroll y un espaciador ocupa su alto (m7-64).

const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const ConversationView := preload("res://addons/forge_agent/ui/dock/conversation_view.gd")


func test_far_views_are_culled_without_moving_the_rest() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var model := SessionModel.new()
	var view := ConversationView.new()
	view.setup(model, Color.ORANGE)
	view.size = Vector2(400, 300)
	tree.root.add_child(view)
	for i in 120:
		model.add_notice("aviso %d\n%s" % [i, "línea\n".repeat(i % 4)])
	await tree.process_frame
	while view.is_building():
		await tree.process_frame
	await _frames(tree, 4)
	var bar := view.get_v_scroll_bar()
	assert_true(view.scroll_vertical > 0, "quedó al fondo")
	assert_true(view._culled.size() > 0, "las de arriba se ocultan (%d)" % view._culled.size())
	var last: Control = view._views[view._order.back()]
	var total := bar.max_value
	var last_y := last.global_position.y
	# Sin ocultar nada, la lista mide lo mismo y la última vista queda en el mismo lugar.
	var culled := view._culled.size()
	view._uncull_all()
	await _frames(tree, 2)
	assert_true(absf(bar.max_value - total) <= 1.0, "el alto total no cambia (%.0f → %.0f)" % [total, bar.max_value])
	assert_true(absf(last.global_position.y - last_y) <= 1.0, "la última vista no se mueve (%.0f → %.0f)" % [last_y, last.global_position.y])
	view._update_culling()
	assert_eq(view._culled.size(), culled, "se vuelven a ocultar las mismas")
	# Arriba de todo no queda nada oculto ni el espaciador.
	view.scroll_vertical = 0
	await _frames(tree, 3)
	assert_eq(view._culled.size(), 0, "al subir vuelven todas")
	assert_false(view._spacer.visible, "sin ocultas no hay espaciador")
	# Otro ancho: los altos cambian, se muestran todas.
	view.scroll_vertical = int(bar.max_value)
	await _frames(tree, 3)
	assert_true(view._culled.size() > 0, "de nuevo abajo, ocultas")
	view.size = Vector2(300, 300)
	await _frames(tree, 1)
	assert_eq(view._culled.size(), 0, "con otro ancho se muestran todas")
	view.queue_free()


func test_removed_and_dropped_views_leave_the_spacer_consistent() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var model := SessionModel.new()
	var view := ConversationView.new()
	view.setup(model, Color.ORANGE)
	view.size = Vector2(400, 300)
	tree.root.add_child(view)
	var entries: Array = []
	for i in 80:
		entries.append(model.add_notice("aviso %d" % i))
	await tree.process_frame
	while view.is_building():
		await tree.process_frame
	await _frames(tree, 4)
	assert_true(view._culled.size() > 2, "hay ocultas")
	var first_id: int = view._order[0]
	view._remove_view(entries[0])
	assert_false(view._culled.has(first_id), "la borrada sale del bloque")
	var sum := 0.0
	for id: int in view._culled:
		sum += float(view._culled[id])
	assert_true(absf(sum - view._culled_height) < 0.01, "el alto del bloque es la suma de las ocultas")
	for i in view._culled.size():
		assert_eq(view._order[i], view._culled.keys()[i], "las ocultas son las primeras del orden")
	view._clear()
	assert_eq(view._culled.size(), 0, "limpiar suelta el bloque")
	assert_false(view._spacer.visible, "y esconde el espaciador")
	view.queue_free()


static func _frames(tree: SceneTree, count: int) -> void:
	for i in count:
		await tree.process_frame
