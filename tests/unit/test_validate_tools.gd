extends "test_case.gd"
## Validadores de física y de TileMapLayers (m14-04), sobre árboles armados acá.

const ValidateTools := preload("res://addons/anvil_mcp/mcp/tools/validate_tools.gd")


func test_physics() -> void:
	var root := Node2D.new()
	var player := CharacterBody2D.new()
	player.name = "Player"
	player.collision_layer = 1
	player.collision_mask = 2
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	player.add_child(shape)
	root.add_child(player)
	var wall := StaticBody2D.new()
	wall.name = "Wall"
	wall.collision_layer = 4  # el jugador mira la capa 2: no lo toca
	root.add_child(wall)
	var coin := Area2D.new()
	coin.name = "Coin"
	coin.collision_mask = 0
	var empty_shape := CollisionShape2D.new()
	empty_shape.name = "Shape"
	coin.add_child(empty_shape)
	root.add_child(coin)
	var loose := CollisionShape2D.new()
	loose.name = "Loose"
	loose.shape = RectangleShape2D.new()
	root.add_child(loose)
	var report := ValidateTools.physics_issues(root)
	var text := "\n".join(report.issues)
	assert_true(text.contains("Wall (StaticBody2D) has no enabled CollisionShape"), "cuerpo sin forma · " + text)
	assert_true(text.contains("Coin/Shape has no shape"), "forma sin shape")
	assert_true(text.contains("Loose is not a direct child of a body"), "forma suelta")
	assert_true(text.contains("Player's collision_mask (layer 2) matches no collision_layer"), "máscara que no cruza nada")
	assert_true(text.contains("Coin has collision_mask 0: it detects nothing"), "área que no detecta nada")
	assert_eq(report.summary, "3 bodies/areas, 3 shapes", "resumen")
	wall.collision_layer = 2
	var fixed := CollisionShape2D.new()
	fixed.shape = RectangleShape2D.new()
	wall.add_child(fixed)
	var after := "\n".join(ValidateTools.physics_issues(root).issues)
	assert_false(after.contains("Player's collision_mask") or after.contains("Wall (StaticBody2D)"), "arreglado, ya no aparece · " + after)
	root.free()


func test_tilemap() -> void:
	var root := Node2D.new()
	var layer := TileMapLayer.new()
	layer.name = "Ground"
	root.add_child(layer)
	layer.set_cell(Vector2i(0, 0), 0, Vector2i(0, 0))
	assert_true("\n".join(ValidateTools.tilemap_issues(root).issues).contains("Ground has 1 cells but no TileSet"), "sin TileSet")
	var tile_set := TileSet.new()
	tile_set.add_physics_layer()
	var atlas := TileSetAtlasSource.new()
	var image := Image.create(32, 16, false, Image.FORMAT_RGBA8)
	atlas.texture = ImageTexture.create_from_image(image)
	atlas.texture_region_size = Vector2i(16, 16)
	atlas.create_tile(Vector2i(0, 0))
	tile_set.add_source(atlas, 0)
	layer.tile_set = tile_set
	layer.set_cell(Vector2i(1, 0), 0, Vector2i(1, 0))  # el atlas no tiene ese tile
	layer.set_cell(Vector2i(2, 0), 5, Vector2i(0, 0))  # ni esa fuente
	var text := "\n".join(ValidateTools.tilemap_issues(root).issues)
	assert_true(text.contains("Ground: 2 cells use a source or atlas tile") and text.contains("(1, 0)") and text.contains("(2, 0)"), "celdas inválidas · " + text)
	assert_true(text.contains("none of its placed tiles has a collision polygon"), "tiles sin colisión con capas de física")
	layer.erase_cell(Vector2i(1, 0))
	layer.erase_cell(Vector2i(2, 0))
	var data := atlas.get_tile_data(Vector2i(0, 0), 0)
	data.add_collision_polygon(0)
	data.set_collision_polygon_points(0, 0, PackedVector2Array([Vector2(-8, -8), Vector2(8, -8), Vector2(8, 8)]))
	var report := ValidateTools.tilemap_issues(root)
	assert_eq(report.issues, PackedStringArray(), "un mapa sano no tiene problemas")
	assert_eq(report.summary, "1 TileMapLayer, 1 cells", "resumen")
	root.free()


## validate_scene (m14-09): NodePaths que no llevan a nada, exports vacíos y agrupado.
func test_scene_tree_issues() -> void:
	var root := Node2D.new()
	var script := GDScript.new()
	script.source_code = "extends Node\n@export var target: NodePath\n@export var weapon: Resource\n"
	script.reload()
	for i in 7:
		var enemy := Node.new()
		enemy.name = "Enemy%d" % i
		enemy.set_script(script)
		enemy.set(&"target", NodePath("../Missing"))
		root.add_child(enemy)
		enemy.owner = root
	var remote := RemoteTransform2D.new()
	remote.name = "Remote"
	remote.remote_path = NodePath("../Nowhere")
	root.add_child(remote)
	remote.owner = root
	var player := AnimationPlayer.new()
	player.root_node = NodePath("../../Outside")  # se salta
	root.add_child(player)
	player.owner = root
	var findings := ValidateTools.Findings.new()
	ValidateTools.tree_issues(root, findings)
	var text := findings.render()
	assert_true(text.contains("- error: Exported `target` = \"../Missing\" points to no node (get_node() fails at runtime) (in Enemy0, Enemy1, Enemy2, Enemy3, Enemy4 and 2 more)"), "export roto, agrupado · " + text)
	assert_true(text.contains("- warning: Property `remote_path` = \"../Nowhere\" points to no node (in Remote)"), "nativa: aviso")
	assert_true(text.contains("- note: Exported `weapon` is empty"), "export vacío: nota")
	assert_false(text.contains("root_node"), "root_node del AnimationPlayer: sale de la escena, no se juzga")
	assert_true(text.find("- error") < text.find("- warning") and text.find("- warning") < text.find("- note"), "errores primero")
	assert_eq(findings.summary(), "1 error, 1 warning, 1 note", "resumen")
	root.get_child(0).set(&"target", NodePath("../Remote"))
	var after := ValidateTools.Findings.new()
	ValidateTools.tree_issues(root, after)
	assert_true(after.render().contains("and 1 more"), "uno arreglado sale de la lista")
	root.free()


## validate_scene en el archivo: recursos que faltan, hermanos con el mismo nombre y ciclos.
func test_scene_disk_issues() -> void:
	var dir := temp_dir("validate_scene")
	_write(dir + "/a.tscn", "[gd_scene load_steps=3 format=3]\n\n[ext_resource type=\"Script\" path=\"res://no/such_script.gd\" id=\"1\"]\n[ext_resource type=\"PackedScene\" path=\"%s/b.tscn\" id=\"2\"]\n\n[node name=\"A\" type=\"Node2D\"]\nscript = ExtResource(\"1\")\n\n[node name=\"Coin\" type=\"Node2D\" parent=\".\"]\n\n[node name=\"Coin\" type=\"Node2D\" parent=\".\"]\n\n[node name=\"B\" parent=\".\" instance=ExtResource(\"2\")]\n" % dir)
	_write(dir + "/b.tscn", "[gd_scene load_steps=2 format=3]\n\n[ext_resource type=\"PackedScene\" path=\"%s/a.tscn\" id=\"1\"]\n\n[node name=\"B\" type=\"Node2D\"]\n\n[node name=\"Back\" parent=\".\" instance=ExtResource(\"1\")]\n" % dir)
	var findings := ValidateTools.Findings.new()
	ValidateTools.disk_issues(dir + "/a.tscn", findings)
	var text := findings.render()
	assert_true(text.contains("Missing script res://no/such_script.gd"), "script que falta · " + text)
	assert_true(text.contains("Siblings with the same name") and text.contains("(in Coin)"), "hermanos repetidos")
	assert_true(text.contains("cycle (the scene cannot load): %s/a.tscn → %s/b.tscn → %s/a.tscn" % [dir, dir, dir]), "ciclo")
	assert_true(findings.has_kind("cycle"), "has_kind")
	_write(dir + "/c.tscn", "[gd_scene format=3]\n\n[node name=\"C\" type=\"Node2D\"]\n\n[node name=\"Coin\" type=\"Node2D\" parent=\".\"]\n\n[node name=\"Coin\" type=\"Node2D\" parent=\"Other\"]\n")
	var clean := ValidateTools.Findings.new()
	ValidateTools.disk_issues(dir + "/c.tscn", clean)
	assert_true(clean.is_empty(), "mismo nombre con padres distintos no es problema · " + clean.render())


## Un camino que sube más arriba de la raíz depende de dónde se instancia la escena: no se juzga.
func test_scene_paths_leaving_the_root() -> void:
	var rock := MeshInstance3D.new()  # skeleton = ".." por defecto
	var findings := ValidateTools.Findings.new()
	ValidateTools.tree_issues(rock, findings)
	assert_true(findings.is_empty(), "MeshInstance3D raíz sin aviso · " + findings.render())
	var root := Node3D.new()
	var child := Node3D.new()
	child.name = "Child"
	root.add_child(child)
	child.owner = root
	var remote := RemoteTransform3D.new()
	remote.name = "Remote"
	child.add_child(remote)
	remote.owner = root
	remote.remote_path = NodePath("../../Gone")  # sube hasta la raíz: dentro de la escena, se juzga
	var inside := ValidateTools.Findings.new()
	ValidateTools.tree_issues(root, inside)
	assert_true(inside.render().contains("`remote_path` = \"../../Gone\""), "dentro de la escena sí · " + inside.render())
	remote.remote_path = NodePath("../../../Outside")
	var outside := ValidateTools.Findings.new()
	ValidateTools.tree_issues(root, outside)
	assert_true(outside.is_empty(), "fuera de la escena no · " + outside.render())
	rock.free()
	root.free()


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
