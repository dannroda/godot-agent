### Tested versions

- Reproducible in: v4.8.beta1.official [4d10419ca], v4.8.dev [e7cfa294a] (master, 2026-10-21)

Regression from #113051 (main screen plugins → docks).

### System information

Linux (Arch, kernel 7.2), headless editor and X11 editor; not renderer-specific.

### Issue description

An editor plugin that still uses the (deprecated) `_has_main_screen()` path leaks one `EditorDock` every time it is disabled.

When a legacy plugin adds its control to the main screen, `LegacyMainScreenContainer::add_child_notify` creates an `EditorDock` with `memnew`, registers it with `add_dock` and stores it in the plugin's `_dock` meta. When the plugin is disabled, `EditorMainScreen::remove_main_plugin` calls `EditorDockManager::remove_dock(dock)`, which takes the dock out of the tree (`_move_dock(p_dock, nullptr)`). Nothing frees it, though: there is no `queue_free`/`memdelete`, and the `_dock` meta is left in place. Each enable/disable cycle leaves one more orphan `EditorDock`, with its `visibility_changed` connection still attached.

Likely fix: in `remove_main_plugin`, after `remove_dock`, free the dock (`dock->queue_free()`) and `remove_meta("_dock")`. Note that the plugin's control has been reparented into the dock, so freeing the dock also frees that control if the plugin didn't free it in `_exit_tree`.

A plugin that uses `add_dock` + `remove_dock` + `queue_free` itself doesn't leak, so this only affects the legacy path. That path is deprecated but still used by many existing addons.

Minor, same code path: without `_get_plugin_icon()`, every enable prints `WARNING: Trying to access a non-existing editor theme icon "LegacyMS"`, because `add_child_notify` calls `set_icon_name(get_plugin_name())`.

### Steps to reproduce

Run the attached project with `godot --headless --editor --path . -- --cycle`. The `driver` plugin enables and disables `legacy_ms` 5 times and counts `EditorDock`s in `Node.get_orphan_node_ids()`:

```
[repro] baseline: orphan EditorDocks = 2
[repro] cycle 1: orphan EditorDocks = 3
[repro] cycle 2: orphan EditorDocks = 4
[repro] cycle 3: orphan EditorDocks = 5
[repro] cycle 4: orphan EditorDocks = 6
[repro] cycle 5: orphan EditorDocks = 7
```

`addons/legacy_ms/plugin.gd`:

```gdscript
@tool
extends EditorPlugin

var panel: Control

func _enter_tree() -> void:
	panel = Label.new()
	panel.text = "Legacy main screen"
	EditorInterface.get_editor_main_screen().add_child(panel)
	_make_visible(false)

func _exit_tree() -> void:
	panel.queue_free()

func _has_main_screen() -> bool:
	return true

func _make_visible(visible: bool) -> void:
	if panel:
		panel.visible = visible

func _get_plugin_name() -> String:
	return "LegacyMS"
```

`addons/driver/plugin.gd` (enabled in project.godot):

```gdscript
@tool
extends EditorPlugin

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
```

### Minimal reproduction project (MRP)

main_screen_orphan.zip (attached)
