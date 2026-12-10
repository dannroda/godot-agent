@tool
extends AcceptDialog
## Diálogo de Project → Tools y del indicador inferior: instala la entrada MCP `godot` en los
## agentes de esta máquina y corre el diagnóstico (Doctor) de la cadena de conexión.

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const AnvilSetup := preload("anvil_setup.gd")

## `() -> Dictionary`: estado actual de AnvilMcp para el diagnóstico.
var state_provider: Callable
## `() -> Dictionary`: entrada stdio `{command, args}` lista para instalar.
var entry_provider: Callable

var _agents_box: VBoxContainer
var _doctor_box: VBoxContainer
var _status_label: Label


func _init() -> void:
	title = I18n.t("AnvilMcp: setup agents & doctor")
	ok_button_text = I18n.t("Close")
	wrap_controls = false
	min_size = Vector2i(560, 440)
	add_button(I18n.t("Refresh"), false, "refresh")
	custom_action.connect(func(action: StringName) -> void:
		if action == &"refresh":
			refresh())
	_build()


func _build() -> void:
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override(&"separation", 10)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(page)
	add_child(scroll)
	var intro := Label.new()
	intro.text = I18n.t("Register the `godot` MCP server in your agents once for every project, or inspect the connection chain.")
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(intro)
	var agents_title := Label.new()
	agents_title.text = I18n.t("Agents on this machine")
	page.add_child(agents_title)
	_agents_box = VBoxContainer.new()
	_agents_box.add_theme_constant_override(&"separation", 6)
	page.add_child(_agents_box)
	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_status_label)
	page.add_child(HSeparator.new())
	var doctor_title := Label.new()
	doctor_title.text = I18n.t("Doctor (diagnostics)")
	page.add_child(doctor_title)
	_doctor_box = VBoxContainer.new()
	_doctor_box.add_theme_constant_override(&"separation", 4)
	page.add_child(_doctor_box)


func refresh() -> void:
	_clear(_agents_box)
	_clear(_doctor_box)
	var entry: Dictionary = entry_provider.call() if entry_provider.is_valid() else {}
	var state: Dictionary = state_provider.call() if state_provider.is_valid() else {}
	for target: Dictionary in AnvilSetup.agent_targets():
		var info := AnvilSetup.inspect_agent(target, entry)
		var status := str(info.get("status", AnvilSetup.STATUS_MISSING))
		var row := HBoxContainer.new()
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text = "%s — %s" % [str(target.name), AnvilSetup.status_label(status)]
		label.tooltip_text = str(target.path)
		row.add_child(label)
		var btn := Button.new()
		btn.text = I18n.t("Reinstall") if status == AnvilSetup.STATUS_OK else (I18n.t("Update") if status == AnvilSetup.STATUS_OUTDATED else I18n.t("Install"))
		btn.disabled = entry.is_empty() or status == AnvilSetup.STATUS_PARSE_ERROR
		btn.pressed.connect(_on_install.bind(target))
		row.add_child(btn)
		_agents_box.add_child(row)
	for check: Dictionary in AnvilSetup.diagnose(state, entry):
		var line := Label.new()
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.text = "%s %s: %s" % ["✓" if bool(check.ok) else "✗", str(check.name), str(check.detail)]
		_doctor_box.add_child(line)


func _on_install(target: Dictionary) -> void:
	var entry: Dictionary = entry_provider.call() if entry_provider.is_valid() else {}
	var res := AnvilSetup.install_agent(target, entry)
	if bool(res.ok):
		_status_label.text = I18n.t("Saved `godot` MCP entry for %s in %s. Reload MCP servers in that agent.") % [str(target.name), str(res.path)]
	else:
		_status_label.text = str(res.error)
	refresh()


static func _clear(container: Control) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()
