extends "test_case.gd"
## Indicador de estado de AnvilMcp en la barra inferior del editor.

const StatusButton := preload("res://addons/anvil_mcp/editor/anvil_status_button.gd")


func test_label_and_tooltip_reflect_state() -> void:
	assert_eq(StatusButton.label_for({"listening": false}), "● MCP · off", "apagado muestra off")
	assert_eq(StatusButton.label_for({"listening": true, "mode": "ask", "held_count": 0}), "● MCP · Ask", "escuchando en Ask")
	assert_eq(StatusButton.label_for({"listening": true, "mode": "auto", "held_count": 0}), "● MCP · Auto", "escuchando en Auto")
	assert_eq(StatusButton.label_for({"listening": true, "mode": "auto", "held_count": 2}), "● MCP · Auto (2)", "muestra cantidad de project tools pendientes")

	var tip := StatusButton.tooltip_for({"listening": true, "url": "http://127.0.0.1:51234/mcp", "mode": "auto", "held_count": 1})
	assert_true(tip.contains("51234"), "tooltip incluye URL/puerto")
	assert_true(tip.contains("Auto"), "tooltip incluye modo")
	assert_true(tip.contains("1"), "tooltip avisa project tools pendientes")


func test_refresh_reads_provider_and_emits_menu_actions() -> void:
	var mode := ["ask"]
	var button := StatusButton.new()
	button.state_provider = func() -> Dictionary:
		return {"listening": true, "url": "http://127.0.0.1:4000/mcp", "mode": mode[0], "held_count": 0}
	button.refresh()
	assert_eq(button.text, "● MCP · Ask", "refresh lee Ask del provider")
	mode[0] = "auto"
	button.refresh()
	assert_eq(button.text, "● MCP · Auto", "refresh lee Auto del provider sin copiar estado")

	var toggled := [false]
	var copied := [false]
	button.toggle_mode_requested.connect(func() -> void: toggled[0] = true)
	button.copy_config_requested.connect(func() -> void: copied[0] = true)
	button.call(&"_on_menu_id", StatusButton.ID_TOGGLE_MODE)
	button.call(&"_on_menu_id", StatusButton.ID_COPY)
	assert_true(toggled[0], "ID_TOGGLE_MODE emite toggle_mode_requested")
	assert_true(copied[0], "ID_COPY emite copy_config_requested")
	button.free()
