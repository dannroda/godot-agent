extends "test_case.gd"
## Presets de proveedores conocidos por API key y su diálogo en Settings → Agentes.

const ApiKeyPresets := preload("res://addons/forge_agent/core/api_key_presets.gd")
const ApiProviderDialog := preload("res://addons/forge_agent/ui/settings/api_provider_dialog.gd")
const SettingsDialog := preload("res://addons/forge_agent/ui/settings/settings_dialog.gd")
const HarnessSettings := preload("res://addons/forge_agent/core/harness_settings.gd")
const ProjectConfig := preload("res://addons/forge_agent/config/project_config.gd")
const AgentProfile := preload("res://addons/forge_agent/core/agent_profile.gd")


func test_all_presets_build_valid_profiles() -> void:
	var settings := HarnessSettings.new()
	var dialog := SettingsDialog.new()
	dialog.setup(settings, ProjectConfig.new())
	(Engine.get_main_loop() as SceneTree).root.add_child(dialog)
	dialog.call(&"_load")
	var profiles: Array = dialog.get(&"_profiles")
	for preset: Dictionary in ApiKeyPresets.PRESETS:
		var data := ApiKeyPresets.build_profile(preset)
		var profile: AgentProfile = AgentProfile.from_dict(data)
		assert_false(profile.id.is_empty(), "preset %s tiene id" % preset.id)
		assert_false(profile.command.is_empty(), "preset %s tiene command" % preset.id)
		profiles.clear()
		profiles.append(profile)
		assert_true(dialog.validate().is_empty(), "preset %s pasa SettingsDialog.validate()" % preset.id)
	dialog.free()


func test_google_ai_studio_preset() -> void:
	var preset := ApiKeyPresets.PRESETS[0]
	assert_eq(preset.id, "google-ai-studio", "primer preset es Google AI Studio")
	var without_model := ApiKeyPresets.build_profile(preset)
	assert_eq(without_model.command, "npx", "usa npx")
	assert_eq(without_model.args, ["-y", "@google/gemini-cli", "--acp"], "args ACP de Gemini CLI")
	assert_eq(without_model.env, {"GEMINI_API_KEY": "$GEMINI_API_KEY"}, "env referencia $GEMINI_API_KEY")

	var with_model := ApiKeyPresets.build_profile(preset, "$MI_GEMINI_KEY", "gemini-2.5-pro")
	assert_eq(with_model.args, ["-y", "@google/gemini-cli", "--acp", "--model", "gemini-2.5-pro"], "agrega --model")
	assert_eq(with_model.env, {"GEMINI_API_KEY": "$MI_GEMINI_KEY"}, "limpia $ inicial y lo prefija una vez")


func test_other_provider_presets() -> void:
	var by_id := {}
	for preset: Dictionary in ApiKeyPresets.PRESETS:
		by_id[preset.id] = preset

	var anthropic := ApiKeyPresets.build_profile(by_id["anthropic-api"], "", "claude-sonnet-4-6")
	assert_eq(anthropic.env, {"ANTHROPIC_API_KEY": "$ANTHROPIC_API_KEY", "ANTHROPIC_MODEL": "claude-sonnet-4-6"}, "Anthropic env + modelo")

	var openai := ApiKeyPresets.build_profile(by_id["openai-api"], "", "gpt-5.4")
	assert_eq(openai.args, ["-y", "@agentclientprotocol/codex-acp", "-c", "model=\"gpt-5.4\""], "OpenAI -c model=...")
	assert_eq(openai.env, {"OPENAI_API_KEY": "$OPENAI_API_KEY"}, "OpenAI env")

	var openai_quoted := ApiKeyPresets.build_profile(by_id["openai-api"], "", "a\\\"b")
	assert_eq(openai_quoted.args, ["-y", "@agentclientprotocol/codex-acp", "-c", "model=\"a\\\\\\\"b\""], "escapa barras y comillas en config_arg")

	var openrouter := ApiKeyPresets.build_profile(by_id["openrouter-claude"])
	assert_eq(openrouter.env, {
		"ANTHROPIC_AUTH_TOKEN": "$OPENROUTER_API_KEY",
		"ANTHROPIC_BASE_URL": "https://openrouter.ai/api",
		"ANTHROPIC_API_KEY": "",
	}, "OpenRouter mapea ANTHROPIC_AUTH_TOKEN y base URL")

	var deepseek := ApiKeyPresets.build_profile(by_id["deepseek-claude"])
	assert_eq(deepseek.env, {
		"ANTHROPIC_AUTH_TOKEN": "$DEEPSEEK_API_KEY",
		"ANTHROPIC_BASE_URL": "https://api.deepseek.com/anthropic",
		"ANTHROPIC_API_KEY": "",
	}, "DeepSeek mapea ANTHROPIC_AUTH_TOKEN, base URL y limpia ANTHROPIC_API_KEY")


func test_validate_env_var_and_unique_id() -> void:
	assert_eq(ApiKeyPresets.validate_env_var("GEMINI_API_KEY"), "", "nombre válido")
	assert_eq(ApiKeyPresets.validate_env_var("$GEMINI_API_KEY"), "", "acepta $ delante")
	assert_false(ApiKeyPresets.validate_env_var("").is_empty(), "rechaza vacío")
	assert_false(ApiKeyPresets.validate_env_var("123_BAD").is_empty(), "rechaza nombre inválido")
	assert_false(ApiKeyPresets.validate_env_var("AIzaSyDummyKey1234567890").is_empty(), "rechaza clave Google AIza")
	assert_false(ApiKeyPresets.validate_env_var("sk-ant-api03-abcdef123456").is_empty(), "rechaza clave sk-")

	var existing := PackedStringArray(["google-ai-studio", "google-ai-studio-2"])
	assert_eq(ApiKeyPresets.unique_id("anthropic-api", existing), "anthropic-api", "id libre queda igual")
	assert_eq(ApiKeyPresets.unique_id("google-ai-studio", existing), "google-ai-studio-3", "incrementa sufijo")


func test_provider_dialog_and_settings_integration() -> void:
	var settings := HarnessSettings.new()
	var dialog := SettingsDialog.new()
	dialog.setup(settings, ProjectConfig.new())
	(Engine.get_main_loop() as SceneTree).root.add_child(dialog)
	dialog.call(&"_load")

	dialog.open_api_providers()
	var provider_dialog: ApiProviderDialog = dialog.get(&"_provider_dialog")
	assert_true(provider_dialog != null, "crea ApiProviderDialog")

	var env_edit: LineEdit = provider_dialog.get(&"_env_edit")
	var env_status: Label = provider_dialog.get(&"_env_status_label")
	var error_label: Label = provider_dialog.get(&"_error_label")
	env_edit.text = "$$GEMINI_API_KEY"
	provider_dialog.call(&"_on_env_changed")
	assert_eq(env_status.text, ApiKeyPresets.validate_env_var("$$GEMINI_API_KEY"), "no limpia $ dos veces en la vista previa de estado")

	env_edit.text = "AIzaSyDummyKey1234567890"
	provider_dialog.call(&"_on_env_changed")
	assert_false(env_status.text.contains("AIzaSyDummyKey1234567890"), "no sugiere exportar la clave literal")
	provider_dialog.call(&"_on_confirmed")
	assert_false(error_label.text.is_empty(), "rechaza clave literal en diálogo")
	assert_true((dialog.get(&"_profiles") as Array).is_empty(), "no agrega perfil si falló la validación")

	env_edit.text = "GEMINI_API_KEY"
	provider_dialog.call(&"_on_env_changed")
	assert_eq(error_label.text, "", "limpia el error previo al corregir la variable")
	provider_dialog.call(&"_on_confirmed")
	assert_eq(error_label.text, "", "limpia error al confirmar")

	var profiles: Array = dialog.get(&"_profiles")
	assert_eq(profiles.size(), 1, "agrega el perfil al diálogo")
	var added: AgentProfile = profiles[0]
	assert_eq(added.id, "google-ai-studio", "id del primer preset")
	assert_true(added.is_default, "primer perfil queda predeterminado")
	assert_true((dialog.get(&"_profile_form") as Control).visible, "abre el formulario del perfil agregado")
	assert_true(dialog.validate().is_empty(), "SettingsDialog valida tras agregar")

	# Si el usuario editó el ID del perfil abierto sin cambiar de ficha, open_api_providers lo guarda antes de calcular unique_id.
	var form_fields: Dictionary = dialog.get(&"_form_fields")
	(form_fields.id as LineEdit).text = "google-ai-studio-2"
	dialog.open_api_providers()
	env_edit.text = "GEMINI_API_KEY"
	provider_dialog.call(&"_on_env_changed")
	assert_eq(error_label.text, "", "limpia el error previo al corregir la variable")
	provider_dialog.call(&"_on_confirmed")
	assert_eq(profiles.size(), 2, "agrega el segundo perfil")
	assert_eq((profiles[0] as AgentProfile).id, "google-ai-studio-2", "conserva el ID editado en el formulario")
	assert_eq((profiles[1] as AgentProfile).id, "google-ai-studio", "usa el ID libre sin duplicar")
	assert_true(dialog.validate().is_empty(), "SettingsDialog valida sin IDs duplicados")
	dialog.free()
