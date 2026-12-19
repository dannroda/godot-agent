extends "test_case.gd"
## Helpers de captura fuera de pantalla 2D/3D y hoja de contacto (m14-11).

const ModelPreview := preload("res://addons/anvil_mcp/common/mcp/model_preview.gd")


func test_strip_find_and_hide_nodes() -> void:
	var root := Node2D.new()
	root.name = "Root"
	var child := Sprite2D.new()
	child.name = "Hero"
	root.add_child(child)
	var ui := ColorRect.new()
	ui.name = "Hud"
	ui.size = Vector2(120, 40)
	root.add_child(ui)
	assert_eq(ModelPreview.find_nodes(root, ["Hero", "Missing"]).size(), 1, "encuentra por nombre")
	assert_eq(ModelPreview.hide_nodes(root, ["Hud"]), 1, "oculta el nodo pedido")
	assert_false(ui.visible, "quedó oculto")
	var rect := ModelPreview.bounds_2d(root)
	assert_eq(rect.size, Vector2.ZERO, "sin Hud visible ni textura en Hero")
	ui.visible = true
	assert_eq(ModelPreview.bounds_2d(root, ModelPreview.find_nodes(root, ["Hud"])).size, Vector2(120, 40), "mide el Control pedido")
	assert_eq(ModelPreview.strip_scripts(root), 0, "sin scripts que quitar")
	root.free()


func test_score_3d_view_and_sheet() -> void:
	var box := AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	var good := Transform3D(Basis.IDENTITY, Vector3(0, 0, 5))
	var scored_good := ModelPreview.score_3d_view(good, 50.0, 4.0 / 3.0, box)
	assert_eq(scored_good.visible_corners, 8, "las 8 esquinas visibles")
	assert_eq(scored_good.warning, "", "buen encuadre sin aviso")
	var bad := Transform3D(Basis.IDENTITY, Vector3(0, 0, -5))
	var scored_bad := ModelPreview.score_3d_view(bad, 50.0, 4.0 / 3.0, box)
	assert_eq(scored_bad.visible_corners, 0, "caja detrás de la cámara")
	assert_true(not str(scored_bad.warning).is_empty(), "avisa si el encuadre es pobre")
	var a := Image.create(32, 24, false, Image.FORMAT_RGBA8)
	a.fill(Color.RED)
	var b := Image.create(32, 24, false, Image.FORMAT_RGBA8)
	b.fill(Color.BLUE)
	var sheet := ModelPreview.compose_sheet([a, b], 2, 4)
	assert_eq(sheet.get_size(), Vector2i(32 * 2 + 4 * 3, 24 + 4 * 2), "tamaño de hoja 2x1")
