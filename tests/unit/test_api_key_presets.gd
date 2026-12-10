extends "test_case.gd"
## Presets de proveedores por API key, selección de CLI, almacén local SecretStore y diálogo.

const ApiKeyPresets := preload("res://addons/forge_agent/core/api_key_presets.gd")
const SecretStore := preload("res://addons/forge_agent/core/secret_store.gd")
const ApiProviderDialog := preload("res://addons/forge_agent/ui/settings/api_provider_dialog.gd")
const SettingsDialog := preload("res://addons/forge_agent/ui/settings/settings_dialog.gd")
const HarnessSettings := preload("res://addons/forge_agent/core/harness_settings.gd")
const ProjectConfig := preload("res://addons/forge_agent/config/project_config.gd")
const AgentProfile := preload("res://addons/forge_agent/core/agent_profile.gd")
const AntigravityAdapter := preload("res://addons/forge_agent/session/agents/antigravity_adapter.gd")


func _fake_resolver(installed: Dictionary) -> Callable:
	return func(binary: String) -> String: return str(installed.get(binary, ""))


func _with_temp_secrets() -> String:
	var dir := OS.get_temp_dir().path_join("forge_secret_store_test_%d" % Time.get_ticks_usec())
	SecretStore.root_override = dir
	return dir


func _cleanup_temp_secrets(dir: String) -> void:
	SecretStore.root_override = ""
	var access := DirAccess.open(dir)
	if access != null:
		for f: String in access.get_files():
			DirAccess.remove_absolute(dir.path_join(f))
		DirAccess.remove_absolute(dir)


func test_secret_store_and_profile_resolution() -> void:
	var tmp := _with_temp_secrets()
	assert_true(SecretStore.is_ref("secret:GEMINI_API_KEY"), "reconoce referencia secret:")
	assert_false(SecretStore.is_ref("secret:123_BAD"), "rechaza nombre inválido en secret:")
	assert_eq(SecretStore.ref_name("secret:GEMINI_API_KEY"), "GEMINI_API_KEY", "extrae nombre")
	assert_eq(SecretStore.make_ref("GEMINI_API_KEY"), "secret:GEMINI_API_KEY", "arma referencia")
	assert_false(SecretStore.has_secret("GEMINI_API_KEY"), "arranca vacío")

	assert_eq(SecretStore.save_secret("GEMINI_API_KEY", "AIzaSyLocalTestSecret999"), OK, "guarda clave local")
	assert_true(SecretStore.has_secret("GEMINI_API_KEY"), "detecta clave guardada")
	assert_eq(SecretStore.get_secret("GEMINI_API_KEY"), "AIzaSyLocalTestSecret999", "lee clave guardada")

	var profile: AgentProfile = AgentProfile.from_dict({
		"id": "agy-api", "display_name": "Antigravity API", "command": "agy",
		"args": ["acp", "--app-data-dir", "antigravity-cli-api"],
		"env": {"GEMINI_API_KEY": "secret:GEMINI_API_KEY"},
	})
	var resolved := profile.resolved_env()
	assert_eq(resolved.get("GEMINI_API_KEY", ""), "AIzaSyLocalTestSecret999", "resolved_env lee SecretStore")
	assert_true("AIzaSyLocalTestSecret999" in AgentProfile.secret_env_values(resolved), "secret_env_values incluye clave de SecretStore para redactar")

	assert_eq(SecretStore.delete_secret("GEMINI_API_KEY"), OK, "borra clave local")
	assert_false(SecretStore.has_secret("GEMINI_API_KEY"), "ya no existe tras borrar")
	_cleanup_temp_secrets(tmp)


func test_all_provider_cli_combinations_validate() -> void:
	var settings := HarnessSettings.new()
	var dialog := SettingsDialog.new()
	dialog.setup(settings, ProjectConfig.new())
	(Engine.get_main_loop() as SceneTree).root.add_child(dialog)
	dialog.call(&"_load")
	var profiles: Array = dialog.get(&"_profiles")
	var resolver := _fake_resolver({"npx": "/usr/bin/npx", "agy": "/usr/bin/agy", "opencode": "/usr/bin/opencode"})
	for provider: Dictionary in ApiKeyPresets.PROVIDERS:
		for entry: Dictionary in provider.get("clis", []):
			var cli_id := str(entry.get("cli", ""))
			for source: String in [ApiKeyPresets.KEY_SOURCE_LOCAL, ApiKeyPresets.KEY_SOURCE_ENV]:
				var data := ApiKeyPresets.build_profile(provider, cli_id, source, "", "", "", "", resolver)
				var profile: AgentProfile = AgentProfile.from_dict(data)
				assert_false(profile.id.is_empty(), "%s/%s tiene id" % [provider.id, cli_id])
				assert_false(profile.command.is_empty(), "%s/%s tiene command" % [provider.id, cli_id])
				profiles.clear()
				profiles.append(profile)
				assert_true(dialog.validate().is_empty(), "%s/%s (%s) pasa SettingsDialog.validate()" % [provider.id, cli_id, source])
	dialog.free()


func test_google_ai_studio_clis_and_path_detection() -> void:
	var google := ApiKeyPresets.PROVIDERS[0]
	assert_eq(google.id, "google-ai-studio", "primer proveedor es Google AI Studio")

	var only_agy := _fake_resolver({"agy": "/home/u/.local/bin/agy", "npx": "/usr/bin/npx"})
	assert_eq(ApiKeyPresets.default_cli_index(google, only_agy), 0, "elige agy si está instalado")
	var agy_profile := ApiKeyPresets.build_profile(google, "agy", ApiKeyPresets.KEY_SOURCE_LOCAL, "", "", "", "", only_agy)
	assert_eq(agy_profile.command, "agy", "usa agy")
	assert_eq(agy_profile.args, ["acp", "--app-data-dir", "antigravity-cli-api"], "aísla app-data-dir de agy")
	assert_eq(agy_profile.env, {"GEMINI_API_KEY": "secret:GEMINI_API_KEY"}, "usa referencia secret:")

	var only_npx := _fake_resolver({"npx": "/usr/bin/npx"})
	assert_eq(ApiKeyPresets.default_cli_index(google, only_npx), 1, "cae a gemini-cli por npx si agy no está")
	var gemini_npx := ApiKeyPresets.build_profile(google, "gemini-cli", ApiKeyPresets.KEY_SOURCE_ENV, "$MI_GEMINI_KEY", "gemini-2.5-pro", "", "", only_npx)
	assert_eq(gemini_npx.command, "npx", "usa npx cuando gemini no está en PATH")
	assert_eq(gemini_npx.args, ["-y", "@google/gemini-cli", "--acp", "--model", "gemini-2.5-pro"], "args ACP + --model vía npx")
	assert_eq(gemini_npx.env, {"GEMINI_API_KEY": "$MI_GEMINI_KEY"}, "limpia $ inicial y lo prefija una vez")

	var has_gemini := _fake_resolver({"gemini": "/usr/local/bin/gemini", "npx": "/usr/bin/npx"})
	var gemini_local := ApiKeyPresets.build_profile(google, "gemini-cli", ApiKeyPresets.KEY_SOURCE_LOCAL, "", "gemini-2.5-pro", "", "", has_gemini)
	assert_eq(gemini_local.command, "gemini", "usa binario gemini local si está en PATH")
	assert_eq(gemini_local.args, ["--acp", "--model", "gemini-2.5-pro"], "args ACP locales sin npx")


func test_other_providers_and_adapters() -> void:
	var by_id := {}
	for provider: Dictionary in ApiKeyPresets.PROVIDERS:
		by_id[provider.id] = provider
	var only_npx := _fake_resolver({"npx": "/usr/bin/npx"})

	var anthropic := ApiKeyPresets.build_profile(by_id["anthropic-api"], "claude-acp", ApiKeyPresets.KEY_SOURCE_ENV, "", "claude-sonnet-4-6", "", "", only_npx)
	assert_eq(anthropic.env, {"ANTHROPIC_API_KEY": "$ANTHROPIC_API_KEY", "ANTHROPIC_MODEL": "claude-sonnet-4-6"}, "Anthropic env + modelo")

	var openai := ApiKeyPresets.build_profile(by_id["openai-api"], "codex-acp", ApiKeyPresets.KEY_SOURCE_ENV, "", "gpt-5.4", "", "", only_npx)
	assert_eq(openai.args, ["-y", "@agentclientprotocol/codex-acp", "-c", "model=\"gpt-5.4\""], "OpenAI -c model=...")
	assert_eq(openai.env, {"OPENAI_API_KEY": "$OPENAI_API_KEY"}, "OpenAI env")

	var openai_quoted := ApiKeyPresets.build_profile(by_id["openai-api"], "codex-acp", ApiKeyPresets.KEY_SOURCE_ENV, "", "a\\\"b", "", "", only_npx)
	assert_eq(openai_quoted.args, ["-y", "@agentclientprotocol/codex-acp", "-c", "model=\"a\\\\\\\"b\""], "escapa barras y comillas en config_arg")

	var openrouter := ApiKeyPresets.build_profile(by_id["openrouter"], "claude-acp", ApiKeyPresets.KEY_SOURCE_LOCAL, "", "", "", "", only_npx)
	assert_eq(openrouter.env, {
		"ANTHROPIC_AUTH_TOKEN": "secret:OPENROUTER_API_KEY",
		"ANTHROPIC_BASE_URL": "https://openrouter.ai/api",
		"ANTHROPIC_API_KEY": "",
	}, "OpenRouter mapea ANTHROPIC_AUTH_TOKEN local y base URL")

	var deepseek := ApiKeyPresets.build_profile(by_id["deepseek"], "claude-acp", ApiKeyPresets.KEY_SOURCE_ENV, "", "", "", "", only_npx)
	assert_eq(deepseek.env, {
		"ANTHROPIC_AUTH_TOKEN": "$DEEPSEEK_API_KEY",
		"ANTHROPIC_BASE_URL": "https://api.deepseek.com/anthropic",
		"ANTHROPIC_API_KEY": "",
	}, "DeepSeek mapea ANTHROPIC_AUTH_TOKEN, base URL y limpia ANTHROPIC_API_KEY")

	assert_eq(AntigravityAdapter.new().api_key_variable(), "GEMINI_API_KEY", "AntigravityAdapter declara GEMINI_API_KEY")


func test_validate_env_var_and_unique_id() -> void:
	assert_eq(ApiKeyPresets.validate_env_var("GEMINI_API_KEY"), "", "nombre válido")
	assert_eq(ApiKeyPresets.validate_env_var("$GEMINI_API_KEY"), "", "acepta $ delante")
	assert_false(ApiKeyPresets.validate_env_var("").is_empty(), "rechaza vacío")
	assert_false(ApiKeyPresets.validate_env_var("123_BAD").is_empty(), "rechaza nombre inválido")
	assert_false(ApiKeyPresets.validate_env_var("AIzaSyDummyKey1234567890").is_empty(), "rechaza clave Google AIza")
	assert_false(ApiKeyPresets.validate_env_var("sk-ant-api03-abcdef123456").is_empty(), "rechaza clave sk-")

	var existing := PackedStringArray(["google-ai-studio-agy", "google-ai-studio-agy-2"])
	assert_eq(ApiKeyPresets.unique_id("anthropic-api-claude-acp", existing), "anthropic-api-claude-acp", "id libre queda igual")
	assert_eq(ApiKeyPresets.unique_id("google-ai-studio-agy", existing), "google-ai-studio-agy-3", "incrementa sufijo")


func test_provider_dialog_local_vault_and_env_modes() -> void:
	var tmp := _with_temp_secrets()
	var settings := HarnessSettings.new()
	var dialog := SettingsDialog.new()
	dialog.setup(settings, ProjectConfig.new())
	(Engine.get_main_loop() as SceneTree).root.add_child(dialog)
	dialog.call(&"_load")

	dialog.open_api_providers()
	var provider_dialog: ApiProviderDialog = dialog.get(&"_provider_dialog")
	assert_true(provider_dialog != null, "crea ApiProviderDialog")
	provider_dialog.cli_resolver = _fake_resolver({"agy": "/usr/local/bin/agy", "npx": "/usr/bin/npx"})
	provider_dialog.open()

	var source_option: OptionButton = provider_dialog.get(&"_source_option")
	var key_edit: LineEdit = provider_dialog.get(&"_key_edit")
	var env_edit: LineEdit = provider_dialog.get(&"_env_edit")
	var env_status: Label = provider_dialog.get(&"_env_status_label")
	var error_label: Label = provider_dialog.get(&"_error_label")

	# Modo almacén local: sin clave guardada ni pegada, rechaza.
	assert_eq(source_option.selected, 0, "arranca en almacén local")
	provider_dialog.call(&"_on_confirmed")
	assert_false(error_label.text.is_empty(), "exige pegar una clave si no hay guardada")
	assert_true((dialog.get(&"_profiles") as Array).is_empty(), "no agrega perfil sin clave")

	# Pega clave -> guarda en SecretStore y crea perfil con referencia secret:.
	key_edit.text = "AIzaSySavedInLocalVault12345"
	provider_dialog.call(&"_on_confirmed")
	assert_eq(error_label.text, "", "limpia error al confirmar con clave local")
	assert_eq(SecretStore.get_secret("GEMINI_API_KEY"), "AIzaSySavedInLocalVault12345", "persiste la clave en SecretStore")
	assert_eq(key_edit.text, "", "limpia el campo de clave tras confirmar")
	var profiles: Array = dialog.get(&"_profiles")
	assert_eq(profiles.size(), 1, "agrega el perfil al diálogo")
	var added: AgentProfile = profiles[0]
	assert_eq(added.id, "google-ai-studio-agy", "id combina proveedor y CLI")
	assert_eq(added.env, {"GEMINI_API_KEY": "secret:GEMINI_API_KEY"}, "perfil guarda referencia y nunca la clave")
	assert_true(added.is_default, "primer perfil queda predeterminado")
	assert_true(dialog.validate().is_empty(), "SettingsDialog valida perfil con secret:")

	# Modo variable de entorno: valida nombre y no limpia $ dos veces.
	dialog.open_api_providers()
	source_option.select(1)
	provider_dialog.call(&"_refresh_key_source")
	env_edit.text = "$$GEMINI_API_KEY"
	provider_dialog.call(&"_on_env_changed")
	assert_eq(env_status.text, ApiKeyPresets.validate_env_var("$$GEMINI_API_KEY"), "no limpia $ dos veces en la vista previa de estado")

	env_edit.text = "AIzaSyDummyKey1234567890"
	provider_dialog.call(&"_on_env_changed")
	assert_false(env_status.text.contains("AIzaSyDummyKey1234567890"), "no sugiere exportar la clave literal")
	provider_dialog.call(&"_on_confirmed")
	assert_false(error_label.text.is_empty(), "rechaza clave literal en modo env")

	env_edit.text = "GEMINI_API_KEY"
	provider_dialog.call(&"_on_env_changed")
	assert_eq(error_label.text, "", "limpia error al corregir variable")
	provider_dialog.call(&"_on_confirmed")
	assert_eq(profiles.size(), 2, "agrega segundo perfil con sufijo único")
	assert_eq((profiles[1] as AgentProfile).id, "google-ai-studio-agy-2", "incrementa sufijo sin duplicar")
	assert_true(dialog.validate().is_empty(), "SettingsDialog valida sin IDs duplicados")

	dialog.free()
	_cleanup_temp_secrets(tmp)
