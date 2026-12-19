@tool
extends EditorPlugin
## Repro: a plugin with _has_main_screen() == true leaves an orphan EditorDock every time it is disabled.
## Run: godot --headless --editor --path . -- --cycle
## Enables and disables legacy_ms 5 times and prints how many EditorDocks are orphaned after each cycle.


func _ready() -> void:
	if "--cycle" in OS.get_cmdline_user_args():
		_cycle.call_deferred()


func _frames(n := 10) -> void:
	for i in n:
		await get_tree().process_frame


func _orphan_docks() -> int:
	var n := 0
	for id in Node.get_orphan_node_ids():
		if instance_from_id(id) is EditorDock:
			n += 1
	return n


func _cycle() -> void:
	await _frames()
	print("[repro] baseline: orphan EditorDocks = %d" % _orphan_docks())
	for i in 5:
		EditorInterface.set_plugin_enabled("legacy_ms", true)
		await _frames()
		EditorInterface.set_plugin_enabled("legacy_ms", false)
		await _frames()
		print("[repro] cycle %d: orphan EditorDocks = %d" % [i + 1, _orphan_docks()])
	get_tree().quit()
