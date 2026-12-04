extends "test_case.gd"
## Diálogo de Settings (M7): carga, validación, overrides de la matriz y destino de cada valor.

const SettingsDialog := preload("res://addons/godot_agent/ui/settings/settings_dialog.gd")
const HarnessSettings := preload("res://addons/godot_agent/core/harness_settings.gd")
const ProjectConfig := preload("res://addons/godot_agent/config/project_config.gd")
const AgentProfile := preload("res://addons/godot_agent/core/agent_profile.gd")
const PermissionPolicy := preload("res://addons/godot_agent/session/permission_policy.gd")
const SessionModel := preload("res://addons/godot_agent/session/session_model.gd")
const SuggestedAgents := preload("res://addons/godot_agent/core/suggested_agents.gd")


## Sin agentes preseteados: los tests cargan tres a mano.
func _dialog(config: ProjectConfig = ProjectConfig.new(), with_agents := true) -> SettingsDialog:
	var settings := HarnessSettings.new()
	if with_agents:
		var list: Array[AgentProfile] = []
		for id: String in ["claude-code", "gemini", "codex"]:
			list.append(AgentProfile.from_dict(AgentProfile.CLAUDE_CODE.merged({"id": id, "default": id == "claude-code"}, true)))
		settings.save_profiles(list)
	var dialog := SettingsDialog.new()
	dialog.setup(settings, config)
	(Engine.get_main_loop() as SceneTree).root.add_child(dialog)
	dialog.call(&"_load")
	return dialog


func test_no_agents_preset() -> void:
	var dialog := _dialog(ProjectConfig.new(), false)
	assert_true((dialog.get(&"_profiles") as Array).is_empty(), "primer arranque: sin agentes")
	assert_true(dialog.validate().is_empty(), "sin agentes se puede guardar el resto")
	dialog.free()


func test_loads_and_validates() -> void:
	var dialog := _dialog()
	assert_true(dialog.validate().is_empty(), "los defaults validan")
	assert_true(dialog.matrix_overrides().is_empty(), "matriz de la spec: sin overrides")
	var profiles: Array = dialog.get(&"_profiles")
	assert_true(profiles.size() >= 1, "carga los perfiles guardados")

	(profiles[0] as AgentProfile).env = {"ANTHROPIC_API_KEY": "sk-ant-123"}
	var error := dialog.validate()
	assert_eq(error.get("section"), SettingsDialog.SettingsSection.AGENTS, "un secreto literal en env no valida")
	assert_true(str(error.get("message")).contains("ANTHROPIC_API_KEY"), "el mensaje nombra la variable")
	(profiles[0] as AgentProfile).env = {"ANTHROPIC_API_KEY": "$ANTHROPIC_API_KEY", "DEBUG": "1"}
	assert_true(dialog.validate().is_empty(), "$VAR sí valida")

	var copy: AgentProfile = AgentProfile.from_dict((profiles[0] as AgentProfile).to_dict())
	profiles.append(copy)
	assert_true(str(dialog.validate().get("message")).contains("Two agents"), "ids repetidos")
	copy.id = "otro"
	copy.is_default = true
	(profiles[0] as AgentProfile).is_default = true
	assert_true(str(dialog.validate().get("message")).contains("default"), "un solo predeterminado")
	dialog.call(&"_make_default", 1)
	assert_true(dialog.validate().is_empty(), "_make_default deja uno solo")

	(dialog.get(&"_pause_spin") as SpinBox).value = 50
	(dialog.get(&"_warn_spin") as SpinBox).value = 80
	assert_eq(dialog.validate().get("section"), SettingsDialog.SettingsSection.ONESHOT, "pausa por debajo del aviso")
	(dialog.get(&"_pause_check") as CheckButton).button_pressed = false
	assert_true(dialog.validate().is_empty(), "sin pausa no importa el umbral")

	(dialog.get(&"_roots_edit") as TextEdit).text = "/tmp/assets\nrelativa/no"
	assert_eq(dialog.validate().get("section"), SettingsDialog.SettingsSection.PERMISSIONS, "carpetas extra: solo rutas absolutas")
	dialog.free()


func test_matrix_overrides() -> void:
	var config := ProjectConfig.new()
	config.permissions = {PermissionPolicy.GROUP_SHELL: {"build": PermissionPolicy.ALLOW}}
	var dialog := _dialog(config)
	var matrix: Dictionary = dialog.get(&"_matrix")
	var shell_build: OptionButton = matrix[PermissionPolicy.GROUP_SHELL][SessionModel.HarnessMode.BUILD]
	assert_eq(SettingsDialog.DECISIONS[shell_build.selected], PermissionPolicy.ALLOW, "carga el override del proyecto")
	assert_eq(dialog.matrix_overrides(), {PermissionPolicy.GROUP_SHELL: {"build": PermissionPolicy.ALLOW}}, "lo devuelve igual")

	var read_ask: OptionButton = matrix[PermissionPolicy.GROUP_READ][SessionModel.HarnessMode.ASK]
	read_ask.select(SettingsDialog.DECISIONS.find(PermissionPolicy.DENY))
	var overrides := dialog.matrix_overrides()
	assert_eq(overrides.get(PermissionPolicy.GROUP_READ), {"ask": PermissionPolicy.DENY}, "solo guarda lo que difiere")
	var policy := PermissionPolicy.new(overrides)
	assert_eq(policy.matrix_value(PermissionPolicy.GROUP_READ, SessionModel.HarnessMode.ASK), PermissionPolicy.DENY, "la política lee el override")

	dialog.call(&"_load_matrix", {})
	assert_true(dialog.matrix_overrides().is_empty(), "volver a la spec limpia los overrides")
	dialog.free()


func test_profile_form_round_trip() -> void:
	var dialog := _dialog()
	dialog.call(&"_edit_profile", 0)
	var fields: Dictionary = dialog.get(&"_form_fields")
	(fields.command as LineEdit).text = "  npx  "
	(fields.args as TextEdit).text = "-y\n\n  @agentclientprotocol/claude-agent-acp  \n"
	(fields.env as TextEdit).text = "ANTHROPIC_API_KEY=$MI_CLAVE\nsin_igual\nDEBUG = 1"
	(fields.account_variable as LineEdit).text = " MI_AGENTE_HOME "
	dialog.call(&"_apply_profile_form")
	var profile: AgentProfile = (dialog.get(&"_profiles") as Array)[0]
	assert_eq(profile.command, "npx", "recorta el comando")
	assert_eq(profile.args, PackedStringArray(["-y", "@agentclientprotocol/claude-agent-acp"]), "args: uno por línea, sin vacías")
	assert_eq(profile.env, {"ANTHROPIC_API_KEY": "$MI_CLAVE", "DEBUG": "1"}, "env: CLAVE=valor, ignora líneas sin =")
	assert_eq(profile.account_variable, "MI_AGENTE_HOME", "la variable de las cuentas, recortada")
	assert_false((dialog.get(&"_profile_form") as Control).visible, "cierra el formulario")

	# Quitar un perfil de más arriba mientras se edita otro: el formulario sigue apuntando al mismo.
	var profiles: Array = dialog.get(&"_profiles")
	var target: AgentProfile = profiles[2]
	dialog.call(&"_edit_profile", 2)
	(fields.display_name as LineEdit).text = "Renombrado"
	dialog.call(&"_remove_profile", 0)
	dialog.call(&"_apply_profile_form")
	assert_eq(target.display_name, "Renombrado", "editar sobrevive a quitar uno de arriba")
	dialog.free()


func test_completion_section() -> void:
	var dialog := _dialog()
	var page: Node = dialog.get(&"_completion_page")
	var profiles: Array = page.call(&"profiles")
	assert_eq(profiles.size(), 1, "carga el perfil LLM default (Ollama)")
	assert_true(dialog.validate().is_empty(), "los defaults del completado validan")

	# Una key pegada en el campo de la variable no se acepta: el harness no guarda claves.
	page.call(&"_edit_profile", 0)
	var fields: Dictionary = page.get(&"_form_fields")
	(fields.api_key_env as LineEdit).text = "sk-abc123-pegada"
	var error := dialog.validate()
	assert_eq(error.get("section"), SettingsDialog.SettingsSection.COMPLETION, "valida la sección Completado")
	assert_true(str(error.get("message")).contains("environment variable"), "explica qué va en el campo")
	page.call(&"_edit_profile", 0)
	(fields.api_key_env as LineEdit).text = "AIzaSyD4x9Qw2LmB7kTr0pZ3vN8cYh1Ue6sJfGo"
	assert_eq(dialog.validate().get("section"), SettingsDialog.SettingsSection.COMPLETION, "una key sin guiones tampoco")
	page.call(&"_edit_profile", 0)
	(fields.api_key_env as LineEdit).text = "$MISTRAL_API_KEY"
	(fields.stops as TextEdit).text = "\\n\\n\nfunc "
	(fields.url as LineEdit).text = "https://api.mistral.ai"
	page.call(&"apply_form")
	var profile: RefCounted = profiles[0]
	assert_eq(profile.get(&"api_key_env"), "MISTRAL_API_KEY", "acepta el nombre con o sin $")
	assert_eq(profile.get(&"stops"), PackedStringArray(["\n\n", "func "]), "stops con escapes, uno por línea")
	assert_true(dialog.validate().is_empty(), "un nombre de variable valida")
	var codestral: RefCounted = preload("res://addons/godot_agent/completion/llm/llm_profile.gd").make("codestral")
	codestral.set(&"api_key_env", "")
	profiles.append(codestral)
	assert_true(str(dialog.validate().get("message")).contains("needs the name"), "codestral sin variable no valida")
	profiles.pop_back()
	assert_true(_has_text(page.get(&"_profile_list") as Node, "api.mistral.ai"), "avisa que un perfil remoto envía código")

	# CRUD: agregar otro del mismo tipo le da un id libre; quitar el activo pasa al siguiente.
	(page.get(&"_kind_option") as OptionButton).select(0)
	for button: Node in page.find_children("*", "Button", true, false):
		if (button as Button).text == "+ Add profile":
			(button as Button).pressed.emit()
	page.call(&"apply_form")
	assert_eq(profiles.size(), 2, "agrega un perfil")
	assert_eq(profiles[1].get(&"id"), "ollama-2", "id libre")
	page.call(&"_make_active", 1)
	page.call(&"_remove_profile", 1)
	assert_eq(page.get(&"_active_id"), profiles[0].get(&"id"), "quitar el activo activa otro")
	page.call(&"_remove_profile", 0)
	(page.get(&"_mode_option") as OptionButton).select(1)
	assert_true(str(dialog.validate().get("message")).contains("need an LLM profile"), "híbrido sin perfiles no valida")
	(page.get(&"_mode_option") as OptionButton).select(0)
	(page.get(&"_corpus_edit") as TextEdit).text = "relativa/no"
	assert_eq(dialog.validate().get("section"), SettingsDialog.SettingsSection.COMPLETION, "corpus extra: rutas absolutas")
	dialog.free()


func test_completion_save() -> void:
	var settings := HarnessSettings.new()
	var config := ProjectConfig.new()
	var page: Node = preload("res://addons/godot_agent/ui/settings/completion_settings_page.gd").new()
	page.set(&"metrics_provider", func() -> Array[Dictionary]:
		return [{"source": "llm", "p50": 210.0, "p95": 480.0, "shown": 4, "accepted": 1, "acceptance": 0.25, "errors": 2}] as Array[Dictionary])
	page.call(&"load_from", settings, config)
	assert_true(_has_text(page.get(&"_metrics_grid") as Node, "1 (25 %)"), "tabla de contadores por fuente")
	(page.get(&"_mode_option") as OptionButton).select(1)
	(page.get(&"_project_check") as CheckBox).button_pressed = false
	(page.get(&"_exclude_edit") as TextEdit).text = "addons/\n  vendor/  \n"
	(page.get(&"_llm_debounce_spin") as SpinBox).value = 350
	(page.get(&"_raw_check") as CheckBox).button_pressed = true
	(page.get(&"_source_checks") as Dictionary)["ngram"].button_pressed = false
	page.call(&"save_to", settings, config)
	assert_eq(settings.completion_mode(), "hybrid", "modo híbrido")
	assert_eq(settings.llm_debounce_ms(), 350, "debounce del LLM")
	assert_true(settings.completion_log_raw(), "log raw")
	assert_false(bool(settings.completion_sources().ngram), "fuente apagada")
	assert_eq(settings.active_llm_profile().id, "ollama", "perfil activo")
	assert_false(config.completion_enabled, "on/off del proyecto va a la config")
	assert_eq(config.completion_exclude, PackedStringArray(["addons/", "vendor/"]), "exclusiones del proyecto")
	page.free()


func _has_text(root: Node, needle: String) -> bool:
	for label: Node in root.find_children("*", "Label", true, false):
		if (label as Label).text.contains(needle):
			return true
	return false


## m12-37: Gemini CLI y el Codex sin comando de 0.1.7 se quitan una vez; uno editado se queda.
func test_retire_old_presets() -> void:
	var settings := HarnessSettings.new()
	var list: Array[AgentProfile] = []
	list.append(AgentProfile.from_dict(AgentProfile.CLAUDE_CODE.merged({"env": {}, "default": true})))
	list.append(AgentProfile.from_dict({"id": "gemini-cli", "display_name": "Gemini CLI", "command": "gemini", "args": [], "env": {}, "default": false}))
	list.append(AgentProfile.from_dict({"id": "codex", "display_name": "Codex", "command": "codex-acp", "args": [], "env": {}, "default": false}))
	settings.save_profiles(list)
	settings.set_active_profile("gemini-cli")
	assert_eq(Array(settings.retire_old_presets()), ["Gemini CLI"], "quita solo el preset sin editar")
	var ids: Array = []
	for profile: AgentProfile in settings.profiles():
		ids.append(profile.id)
	assert_eq(ids, ["claude-code", "codex"], "el Codex con comando se queda")
	assert_eq(settings.active_profile().id, "claude-code", "el activo quitado vuelve al default")
	list.append(AgentProfile.from_dict({"id": "gemini-cli", "display_name": "Gemini CLI", "command": "gemini"}))
	settings.save_profiles(list)
	assert_true(settings.retire_old_presets().is_empty(), "una sola vez")


## m12-12: «Al abrir el editor» se lee de los settings de usuario.
func test_on_open_setting() -> void:
	var dialog := _dialog()
	var settings: HarnessSettings = dialog.get(&"_settings")
	var option: OptionButton = dialog.get(&"_on_open_option")
	assert_false(settings.continue_on_open(), "por defecto muestra las sesiones")
	assert_eq(option.get_selected_id(), HarnessSettings.ON_OPEN_LIST, "el desplegable lo refleja")
	settings.set_value(HarnessSettings.KEY_ON_OPEN, HarnessSettings.ON_OPEN_CONTINUE)
	dialog.call(&"_load")
	assert_true(settings.continue_on_open(), "continuar la última")
	assert_eq(option.get_selected_id(), HarnessSettings.ON_OPEN_CONTINUE, "y el desplegable también")
	dialog.free()


## m11-55: ofrecer «Arreglar con el agente» en un run manual con error, prendido por defecto.
func test_run_error_setting() -> void:
	var dialog := _dialog()
	var settings: HarnessSettings = dialog.get(&"_settings")
	var check: CheckButton = dialog.get(&"_run_error_check")
	assert_true(settings.offer_fix_on_run_error(), "por defecto ofrece arreglar")
	assert_true(check.button_pressed, "la casilla lo refleja")
	settings.set_value(HarnessSettings.KEY_RUN_ERROR_FIX, false)
	dialog.call(&"_load")
	assert_false(settings.offer_fix_on_run_error() or check.button_pressed, "apagado: ni el ajuste ni la casilla")
	dialog.free()


## m12-21: sin agentes, los sugeridos; con agentes, la lista y el formulario al lado, y la estrella.
func test_agents_page() -> void:
	var dialog := _dialog(ProjectConfig.new(), false)
	var suggested: Control = dialog.get(&"_suggested_box")
	assert_true(suggested.visible, "sin agentes: los sugeridos")
	assert_true(_has_text(suggested, "Claude Code") and _has_text(suggested, "Google Antigravity"), "con su nombre")
	dialog.add_suggested(SuggestedAgents.AGENTS[0])
	var profiles: Array = dialog.get(&"_profiles")
	assert_eq(profiles.size(), 1, "Claude Code se agrega directo")
	assert_true((profiles[0] as AgentProfile).is_default and (profiles[0] as AgentProfile).command == "npx", "el primero queda predeterminado")
	assert_false(suggested.visible, "con un agente, se van los sugeridos")
	var stars := (dialog.get(&"_profile_list") as Node).find_children("*", "Button", true, false).filter(func(button: Node) -> bool: return (button as Button).text == "★")
	assert_eq(stars.size(), 1, "estrella en el predeterminado")
	dialog.call(&"_edit_profile", 0)
	assert_true((dialog.get(&"_profile_form") as Control).visible, "clic en el agente: su formulario")
	dialog.free()



## m18-08: un perfil con el antigravity-acp del registro se ofrece pasar a `agy acp`, si agy está.
func test_cli_upgrade() -> void:
	var old := {"id": "antigravity-acp", "display_name": "Google Antigravity", "command": "/home/u/.local/share/godot/godot_agent/agents/antigravity-acp/1.5.2/agy_acp_server.par", "args": ["--uid="], "env": {"A": "1"}, "default": true}
	var upgraded := SuggestedAgents.cli_upgrade(old, "/usr/bin/agy")
	assert_eq(upgraded.command, "agy", "pasa al comando de la CLI")
	assert_eq(upgraded.args, ["acp"], "con su ACP y sin los argumentos del binario")
	assert_true(upgraded.id == "antigravity-acp" and upgraded.default and upgraded.env == {"A": "1"}, "conserva id, predeterminado y entorno")
	assert_eq(SuggestedAgents.cli_upgrade(old, ""), {}, "sin agy instalado no se ofrece")
	assert_eq(SuggestedAgents.cli_upgrade(AgentProfile.ANTIGRAVITY.merged({"env": {}}), "/usr/bin/agy"), {}, "un perfil que ya es agy acp no se ofrece")
	assert_eq(SuggestedAgents.cli_upgrade(AgentProfile.CLAUDE_CODE.merged({"env": {}}), "/usr/bin/agy"), {}, "otro agente no se ofrece")

## m12-22: la celda que difiere del default se marca y «↺» vuelve la columna a la spec.
func test_matrix_cells_and_column_reset() -> void:
	var config := ProjectConfig.new()
	config.permissions = {PermissionPolicy.GROUP_SHELL: {"build": PermissionPolicy.ALLOW}}
	var dialog := _dialog(config)
	var matrix: Dictionary = dialog.get(&"_matrix")
	var changed: OptionButton = matrix[PermissionPolicy.GROUP_SHELL][SessionModel.HarnessMode.BUILD]
	var same: OptionButton = matrix[PermissionPolicy.GROUP_READ][SessionModel.HarnessMode.BUILD]
	assert_true(changed.has_theme_stylebox_override(&"normal") and not changed.tooltip_text.is_empty(), "la cambiada se resalta y dice el default")
	assert_false(same.has_theme_stylebox_override(&"normal"), "la de siempre, no")
	assert_true(changed.get_item_icon(changed.selected) != null, "con su punto de color")
	dialog.call(&"_reset_matrix_column", SessionModel.HarnessMode.BUILD)
	assert_true(dialog.matrix_overrides().is_empty(), "la columna vuelve a la spec")
	assert_false(changed.has_theme_stylebox_override(&"normal"), "y deja de resaltarse")
	dialog.free()


## m12-24: arriba lo que se usa; los números del completado en «Avanzado», plegado.
func test_completion_advanced_folded() -> void:
	var page: Node = preload("res://addons/godot_agent/ui/settings/completion_settings_page.gd").new()
	var advanced: FoldableContainer = page.get(&"_advanced")
	assert_true(advanced.folded, "plegado de entrada")
	for name: StringName in [&"_threshold_spin", &"_margin_spin", &"_debounce_spin", &"_llm_debounce_spin", &"_corpus_edit"]:
		assert_true(advanced.is_ancestor_of(page.get(name) as Node), "%s en Avanzado" % name)
	for name: StringName in [&"_enabled_check", &"_mode_option", &"_multiline_check"]:
		assert_false(advanced.is_ancestor_of(page.get(name) as Node), "%s a la vista" % name)
	page.free()


## m12-26: la sección con cambios sin guardar lleva un punto; al volver al valor de antes se va.
func test_dirty_sections() -> void:
	var dialog := _dialog()
	var nav: ItemList = dialog.get(&"_nav")
	dialog.call(&"_snapshot_sections")
	var interface := SettingsDialog.SettingsSection.GENERAL
	assert_true(nav.get_item_tooltip(interface).is_empty(), "recién abierto, sin marcas")
	var update_check: CheckButton = dialog.get(&"_update_check")
	update_check.button_pressed = not update_check.button_pressed
	dialog.call(&"_refresh_dirty")
	assert_false(nav.get_item_tooltip(interface).is_empty(), "Interfaz cambió")
	assert_true(nav.get_item_tooltip(SettingsDialog.SettingsSection.AGENTS).is_empty(), "Agentes no")
	assert_true(not (dialog.get(&"_changes_label") as Label).text.is_empty(), "el pie dice qué sección tiene cambios (m21-17)")
	update_check.button_pressed = not update_check.button_pressed
	dialog.call(&"_refresh_dirty")
	assert_true(nav.get_item_tooltip(interface).is_empty(), "de vuelta como estaba")
	dialog.free()


## El modelo de cada modo del perfil (m11-38): se lista con «Olvidar», que se aplica al guardar.
func test_mode_models() -> void:
	var dialog := _dialog()
	var settings: HarnessSettings = dialog.get(&"_settings")
	var store := preload("res://addons/godot_agent/core/mode_models.gd").new(settings)
	store.remember("claude-code", SessionModel.HarnessMode.ASK, "opus", "Opus")
	store.remember("claude-code", SessionModel.HarnessMode.ONESHOT, "haiku", "Haiku")
	dialog.call(&"_edit_profile", 0)
	var box: VBoxContainer = dialog.get(&"_mode_models_box")
	var rows := box.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer and not c.is_queued_for_deletion())
	assert_eq(rows.size(), 2, "una fila por modo recordado (One-shot también)")
	assert_eq((rows[0].get_child(0) as Label).text, "Ask: Opus", "modo y nombre")
	(rows[0].get_child(1) as Button).pressed.emit()
	rows = box.get_children().filter(func(c: Node) -> bool: return c is HBoxContainer and not c.is_queued_for_deletion())
	assert_eq(rows.size(), 1, "olvidado en el formulario")
	assert_eq(str(store.get_model("claude-code", SessionModel.HarnessMode.ASK).get("value", "")), "opus", "todavía no en la tienda")
	dialog.call(&"_apply_model_forgets")  # lo que hace _on_save (que además escribe project_config.tres)
	assert_eq(store.get_model("claude-code", SessionModel.HarnessMode.ASK), {}, "al guardar, olvidado")
	assert_eq(str(store.get_model("claude-code", SessionModel.HarnessMode.ONESHOT).value), "haiku", "el resto sigue")
	dialog.call(&"_edit_profile", 1)
	var hints := box.get_children().filter(func(c: Node) -> bool: return c is Label and not c.is_queued_for_deletion())
	assert_true(hints.size() == 1 and (hints[0] as Label).text.contains("composer"), "sin nada recordado, explica cómo se elige")
	dialog.free()


## m21-23: buscar un ajuste deja a la vista lo que coincide y apaga las secciones sin nada.
func test_search() -> void:
	var dialog := _dialog()
	var nav: ItemList = dialog.get(&"_nav")
	var update_check: CheckButton = dialog.get(&"_update_check")
	var hidden_before: Array = dialog.find_children("*", "Control", true, false).filter(func(c: Control) -> bool: return not c.visible)
	var found: int = dialog.filter_settings(update_check.text.substr(0, 12))
	assert_true(found >= 1 and update_check.visible, "la fila que coincide queda")
	assert_false((dialog.get(&"_timeout_spin") as Control).get_parent().visible, "una que no, se oculta")
	assert_true(nav.is_item_disabled(SettingsDialog.SettingsSection.PERMISSIONS), "Permisos sin nada queda apagada")
	assert_eq(dialog.filter_settings("zzzz-nada"), 0, "nada coincide")
	dialog.filter_settings("")
	assert_true((dialog.get(&"_timeout_spin") as Control).get_parent().visible, "vacío, vuelve todo")
	assert_false(nav.is_item_disabled(SettingsDialog.SettingsSection.PERMISSIONS), "y las secciones")
	var hidden_after: Array = dialog.find_children("*", "Control", true, false).filter(func(c: Control) -> bool: return not c.visible)
	assert_eq(hidden_after.size(), hidden_before.size(), "lo que estaba oculto sigue igual")
	dialog.filter_settings("zzzz-nada")
	(dialog.get(&"_search") as LineEdit).text = "zzzz-nada"
	dialog.call(&"_load")  # lo que hace open() antes de mostrarse
	assert_true((dialog.get(&"_search") as LineEdit).text.is_empty() and not nav.is_item_disabled(SettingsDialog.SettingsSection.AGENTS), "al reabrir, sin la búsqueda de antes")
	dialog.free()
