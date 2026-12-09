extends "test_case.gd"
## Snapshots por turno (m11-01, m11-02) sobre un repo de git temporal: qué cambió un turno y volver
## atrás un archivo o todo, sin tocar la rama, el index ni HEAD del usuario.

const TurnSnapshots := preload("res://addons/forge_agent/session/turn_snapshots.gd")
const AddonUpdater := preload("res://addons/forge_anvil_common/core/addon_updater.gd")
const SessionController := preload("res://addons/forge_agent/session/session_controller.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")
const TurnChanges := preload("res://addons/forge_agent/ui/turn_changes.gd")
const SessionCoordinator := preload("res://addons/forge_agent/session/session_coordinator.gd")


func test_parse_diff() -> void:
	var parsed := TurnSnapshots.parse_diff("3\t1\tplayer.gd\n-\t-\ticon.png\n0\t5\told.gd", "M\tplayer.gd\nA\ticon.png\nD\told.gd")
	assert_eq(parsed.files.map(func(f: Dictionary) -> String: return "%s %s +%d -%d" % [f.status, f.path, f.added, f.removed]),
		["M player.gd +3 -1", "A icon.png +0 -0", "D old.gd +0 -5"], "estado y líneas; binarios sin líneas")
	assert_eq([parsed.added, parsed.removed], [3, 6], "totales")


func test_snapshots_in_a_repo() -> void:
	if OS.execute("git", ["--version"]) != 0:
		return
	var root := ProjectSettings.globalize_path("user://unit_tests/turn_snapshots")
	AddonUpdater._remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	_write(root.path_join("a.gd"), "a1\n")
	_write(root.path_join("keep.gd"), "keep\n")
	_write(root.path_join(".gitignore"), "ignored.txt\n")
	for args: Array in [["init", "-q"], ["-c", "user.name=t", "-c", "user.email=t@t", "add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "base"]]:
		OS.execute("git", PackedStringArray(["-C", root]) + PackedStringArray(args))
	var head_before := _git(root, ["rev-parse", "HEAD"])
	_write(root.path_join("staged.gd"), "user staged this\n")
	_git(root, ["add", "staged.gd"])
	var snapshots := TurnSnapshots.new(root)
	assert_true(await snapshots.setup(), "git disponible")
	var start := await snapshots.take("s1")
	assert_false(start.is_empty(), "snapshot al empezar")

	# El turno: cambia a.gd, crea b.gd, borra keep.gd y algo ignorado.
	_write(root.path_join("a.gd"), "a2\n")
	_write(root.path_join("b.gd"), "new\n")
	_write(root.path_join("ignored.txt"), "x")
	DirAccess.remove_absolute(root.path_join("keep.gd"))
	var end := await snapshots.take("s1")
	var changes: Dictionary = await snapshots.diff(start, end)
	var summary: Array = changes.files.map(func(f: Dictionary) -> String: return "%s %s" % [f.status, f.path])
	summary.sort()
	assert_eq(summary, ["A b.gd", "D keep.gd", "M a.gd"], "lo que cambió el turno, sin lo ignorado")
	assert_eq(await snapshots.text_at(start, "a.gd"), "a1", "el texto de antes")

	var one: Dictionary = await snapshots.restore("s1", start, PackedStringArray(["a.gd"]))
	assert_eq(Array(one.changed), ["a.gd"], "volver un archivo")
	assert_eq(FileAccess.get_file_as_string(root.path_join("a.gd")), "a1\n", "a.gd como antes")
	assert_true(FileAccess.file_exists(root.path_join("b.gd")), "lo demás queda")

	var all: Dictionary = await snapshots.restore("s1", start)
	var restored := Array(all.changed)
	restored.sort()
	assert_eq(restored, ["b.gd", "keep.gd"], "volver todo lo que quedaba")
	assert_false(FileAccess.file_exists(root.path_join("b.gd")), "lo creado se borra")
	assert_eq(FileAccess.get_file_as_string(root.path_join("keep.gd")), "keep\n", "lo borrado vuelve")
	assert_true(FileAccess.file_exists(root.path_join("ignored.txt")), "lo ignorado no se toca")
	await snapshots.restore("s1", all.before)
	assert_eq(FileAccess.get_file_as_string(root.path_join("b.gd")), "new\n", "volver atrás se deshace con el snapshot de antes")
	assert_eq(_git(root, ["rev-parse", "HEAD"]), head_before, "HEAD no se movió")
	assert_eq(_git(root, ["diff", "--cached", "--name-only"]), "staged.gd", "el index del usuario sigue igual")
	assert_true(_git(root, ["for-each-ref", "refs/godot-agent/turns/s1/"]).split("\n", false).size() >= 3, "snapshots en sus refs")

	# El aviso de fin de turno (m11-02): los archivos y las acciones con sus snapshots.
	var controller := SessionController.new()
	controller.setup(SessionModel.new(), AgentLog.new(), root)
	controller.snapshots = snapshots
	controller.session_key = "s2"
	var turn_start := await snapshots.take("s2")
	_write(root.path_join("c.gd"), "c\n")
	await controller.call(&"_report_turn_changes", turn_start)
	var notice: Variant = controller.model.entries()[-1]
	assert_true(str(notice.text).contains("c.gd"), "aviso con el archivo: %s" % notice.text)
	assert_eq(notice.actions.map(func(action: Dictionary) -> String: return action.id), [SessionController.ACTION_TURN_CHANGES, SessionController.ACTION_TURN_RESTORE, SessionController.ACTION_SECOND_OPINION], "ver cambios, volver atrás y segunda opinión (m11-28)")
	assert_eq(notice.actions[2].data, {"session": "s2", "diff": true}, "la segunda opinión con el diff de esa pestaña")
	assert_eq([notice.actions[0].data.session, notice.actions[0].data.start], ["s2", turn_start], "con la sesión y el snapshot del inicio")
	var count := controller.model.entries().size()
	await controller.call(&"_report_turn_changes", await snapshots.take("s2"))
	assert_eq(controller.model.entries().size(), count, "un turno sin cambios no avisa")

	# De quién es cada archivo (m11-95): lo que otra sesión tomó en el medio no es de este turno.
	controller.others_written = func(_since: int) -> Dictionary: return {SessionCoordinator.normalize(root.path_join("d.gd")): "Session 2", SessionCoordinator.normalize(root.path_join("e.gd")): "Session 2"}
	var mixed_start := await snapshots.take("s2")
	var mark := controller.model.entry_mark()
	_write(root.path_join("c.gd"), "c2\n")
	_write(root.path_join("d.gd"), "d\n")
	_write(root.path_join("e.gd"), "e\n")
	controller.model.apply_update({"sessionUpdate": "tool_call", "toolCallId": "t2", "title": "Edit e.gd", "kind": "edit", "status": "completed", "locations": [{"path": root.path_join("e.gd")}]})
	await controller.call(&"_report_turn_changes", mixed_start, mark, -1.0, 0)
	var mixed: Variant = controller.model.entries()[-1]
	assert_true(str(mixed.text).contains("2 files") and str(mixed.text).contains("Other sessions changed 1 file"), "cuenta lo propio y avisa lo ajeno: %s" % mixed.text)
	var data: Dictionary = mixed.actions[0].data
	var authors := {}
	for file: Dictionary in data.files:
		authors[file.path] = str(file.get("author", ""))
	assert_eq(authors, {"c.gd": "", "d.gd": "Session 2", "e.gd": ""}, "d.gd es de la otra; e.gd lo nombró una tool de este turno; c.gd nadie lo tomó")
	assert_eq(TurnChanges.turn_paths(data), PackedStringArray(["c.gd", "e.gd"]), "deshacer el turno toca solo lo propio")
	assert_eq(TurnChanges.others_paths(data), PackedStringArray(["d.gd"]), "y avisa lo ajeno")

	# Ver cambios de la sesión: desde el primer turno con snapshot, con lo ajeno marcado.
	assert_false(controller.has_session_changes(), "sin turnos por prompt(), nada")
	controller.set(&"_session_changes_from", {"sha": turn_start, "msec": 0})
	var whole: Dictionary = await controller.session_changes()
	assert_true(whole.get("whole_session", false), "marcado como de la sesión")
	var whole_authors := {}
	for file: Dictionary in whole.files:
		whole_authors[file.path] = str(file.get("author", ""))
	assert_eq(whole_authors, {"c.gd": "", "d.gd": "Session 2", "e.gd": ""}, "lo de toda la sesión, d.gd de la otra")
	var refs_before := _git(root, ["for-each-ref", "refs/godot-agent/turns/s2/"]).split("\n", false).size()
	await controller.session_changes()
	assert_eq(_git(root, ["for-each-ref", "refs/godot-agent/turns/s2/"]).split("\n", false).size(), refs_before, "mirar los cambios de la sesión no toma un snapshot (el contador vivo lo tomaría como inicio del turno)")


func _git(root: String, args: Array) -> String:
	var output := []
	OS.execute("git", PackedStringArray(["-C", root]) + PackedStringArray(args), output, true)
	return "".join(output).strip_edges()


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## m11-96: lo de varias sesiones de una cuenta, juntas: lo suyo de cada una, una vez, solo para ver.
func test_merge_session_changes() -> void:
	var a := {"session": "s1", "start": "aaa", "end": "a2", "since_msec": 200, "files": [{"path": "x.gd", "added": 1, "removed": 0}, {"path": "y.gd", "added": 2, "removed": 0, "author": "Session 2"}]}
	var b := {"session": "s2", "start": "bbb", "end": "b2", "since_msec": 100, "files": [{"path": "y.gd", "added": 3, "removed": 1}, {"path": "x.gd", "added": 1, "removed": 0, "author": "Session 1"}]}
	var merged := SessionController.merge_session_changes([a, {}, b])
	assert_eq(merged.start, "bbb", "desde la que empezó primero")
	assert_eq(merged.files.map(func(file: Dictionary) -> String: return file.path), ["y.gd", "x.gd"], "lo de cada una, sin repetir")
	assert_true(merged.live and merged.group, "solo para ver, sin un agente a quien comentarle")
	assert_eq(SessionController.merge_session_changes([{}, {}]), {}, "sin cambios, nada")
