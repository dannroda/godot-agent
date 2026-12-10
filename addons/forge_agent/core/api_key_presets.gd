@tool
extends RefCounted
## Presets de proveedores por API key separados de la CLI ACP que los ejecuta.
## Nunca guarda claves literales en perfiles: cada perfil referencia una clave local
## (`secret:<NOMBRE>`, almacenada fuera del proyecto) o una variable del entorno (`$NOMBRE`).

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const CommandResolver := preload("res://addons/forge_anvil_common/transport/command_resolver.gd")
const SecretStore := preload("secret_store.gd")

const KEY_SOURCE_LOCAL := "local"
const KEY_SOURCE_ENV := "env"

const CLIS: Dictionary = {
	"agy": {
		"id": "agy",
		"name": "Google Antigravity (agy)",  # i18n
		"binary": "agy",
		"args": ["acp", "--app-data-dir", "antigravity-cli-api"],
		"npx_args": [],
		"model_mode": "none",
		"note": "Uses a separate --app-data-dir so API key auth does not overwrite your subscription login. Pick \"Gemini API key\" if prompted on first connect.",  # i18n
	},
	"gemini-cli": {
		"id": "gemini-cli",
		"name": "Gemini CLI",  # i18n
		"binary": "gemini",
		"args": ["--acp"],
		"npx_args": ["-y", "@google/gemini-cli", "--acp"],
		"model_mode": "arg",
		"model_flag": "--model",
		"note": "Uses local gemini in PATH if installed, otherwise runs @google/gemini-cli via npx.",  # i18n
	},
	"claude-acp": {
		"id": "claude-acp",
		"name": "Claude Code (ACP adapter)",  # i18n
		"binary": "claude-agent-acp",
		"args": [],
		"npx_args": ["-y", "@agentclientprotocol/claude-agent-acp"],
		"model_mode": "env",
		"model_env": "ANTHROPIC_MODEL",
		"note": "Claude Code has no native ACP subcommand: uses @agentclientprotocol/claude-agent-acp (local or via npx).",  # i18n
	},
	"codex-acp": {
		"id": "codex-acp",
		"name": "Codex (ACP adapter)",  # i18n
		"binary": "codex-acp",
		"args": [],
		"npx_args": ["-y", "@agentclientprotocol/codex-acp"],
		"model_mode": "config_arg",
		"model_flag": "-c",
		"model_format": "model=\"%s\"",
		"note": "Codex uses @agentclientprotocol/codex-acp (local or via npx).",  # i18n
	},
	"opencode": {
		"id": "opencode",
		"name": "OpenCode",  # i18n
		"binary": "opencode",
		"args": ["acp"],
		"npx_args": [],
		"model_mode": "none",
		"note": "Requires OpenCode installed in PATH (native opencode acp).",  # i18n
	},
}

const PROVIDERS: Array[Dictionary] = [
	{
		"id": "google-ai-studio",
		"name": "Google AI Studio (Gemini)",  # i18n
		"default_key_name": "GEMINI_API_KEY",
		"clis": [
			{"cli": "agy", "env_var": "GEMINI_API_KEY", "extra_env": {}, "model_placeholder": ""},
			{"cli": "gemini-cli", "env_var": "GEMINI_API_KEY", "extra_env": {}, "model_placeholder": "gemini-2.5-pro"},
			{"cli": "opencode", "env_var": "GEMINI_API_KEY", "extra_env": {}, "model_placeholder": ""},
		],
	},
	{
		"id": "anthropic-api",
		"name": "Anthropic API",  # i18n
		"default_key_name": "ANTHROPIC_API_KEY",
		"clis": [
			{"cli": "claude-acp", "env_var": "ANTHROPIC_API_KEY", "extra_env": {}, "model_placeholder": "claude-sonnet-4-6"},
			{"cli": "opencode", "env_var": "ANTHROPIC_API_KEY", "extra_env": {}, "model_placeholder": ""},
		],
	},
	{
		"id": "openai-api",
		"name": "OpenAI API",  # i18n
		"default_key_name": "OPENAI_API_KEY",
		"clis": [
			{"cli": "codex-acp", "env_var": "OPENAI_API_KEY", "extra_env": {}, "model_placeholder": "gpt-5.4"},
			{"cli": "opencode", "env_var": "OPENAI_API_KEY", "extra_env": {}, "model_placeholder": ""},
		],
	},
	{
		"id": "openrouter",
		"name": "OpenRouter",  # i18n
		"default_key_name": "OPENROUTER_API_KEY",
		"clis": [
			{
				"cli": "claude-acp",
				"env_var": "ANTHROPIC_AUTH_TOKEN",
				"extra_env": {"ANTHROPIC_BASE_URL": "https://openrouter.ai/api", "ANTHROPIC_API_KEY": ""},
				"model_placeholder": "anthropic/claude-sonnet-4",
			},
			{"cli": "opencode", "env_var": "OPENROUTER_API_KEY", "extra_env": {}, "model_placeholder": ""},
		],
	},
	{
		"id": "deepseek",
		"name": "DeepSeek API",  # i18n
		"default_key_name": "DEEPSEEK_API_KEY",
		"clis": [
			{
				"cli": "claude-acp",
				"env_var": "ANTHROPIC_AUTH_TOKEN",
				"extra_env": {"ANTHROPIC_BASE_URL": "https://api.deepseek.com/anthropic", "ANTHROPIC_API_KEY": ""},
				"model_placeholder": "deepseek-chat",
			},
		],
	},
]

static var _digit_regex := RegEx.create_from_string("[0-9]")


static func clean_var_name(raw: String) -> String:
	return raw.strip_edges().trim_prefix("$")


static func env_is_set(raw: String) -> bool:
	var clean := clean_var_name(raw)
	return not clean.is_empty() and not OS.get_environment(clean).is_empty()


static func looks_like_key(text: String) -> bool:
	if text.begins_with("sk-") or text.begins_with("AIza"):
		return true
	return text.length() >= 20 and text.to_upper() != text and text.to_lower() != text and _digit_regex.search(text) != null


static func validate_env_var(raw: String) -> String:
	var clean := clean_var_name(raw)
	if clean.is_empty():
		return I18n.t("Enter the name of the environment variable that holds the API key.")
	if looks_like_key(clean) or not SecretStore.is_valid_name(clean):
		return I18n.t("Enter the name of an environment variable (for example GEMINI_API_KEY), not the key itself.")
	return ""


static func unique_id(base: String, existing_ids: PackedStringArray) -> String:
	if not existing_ids.has(base):
		return base
	var index := 2
	while existing_ids.has("%s-%d" % [base, index]):
		index += 1
	return "%s-%d" % [base, index]


static func cli_spec(cli_id: String) -> Dictionary:
	return CLIS.get(cli_id, {})


static func provider_cli_entry(provider: Dictionary, cli_id: String) -> Dictionary:
	var entries: Array = provider.get("clis", [])
	for entry: Variant in entries:
		if entry is Dictionary and str((entry as Dictionary).get("cli", "")) == cli_id:
			return entry as Dictionary
	return entries[0] as Dictionary if not entries.is_empty() else {}


static func resolve_cli(cli_id: String, resolver: Callable = Callable()) -> Dictionary:
	var spec := cli_spec(cli_id)
	var binary := str(spec.get("binary", ""))
	var lookup := resolver if resolver.is_valid() else Callable(CommandResolver, &"resolve")
	var found: String = str(lookup.call(binary)) if not binary.is_empty() else ""
	if not found.is_empty():
		return {"command": binary, "args": (spec.get("args", []) as Array).duplicate(), "installed": true, "via_npx": false, "available": true, "path": found}
	var npx_args: Array = spec.get("npx_args", [])
	if not npx_args.is_empty():
		var npx_path: String = str(lookup.call("npx"))
		return {"command": "npx", "args": npx_args.duplicate(), "installed": false, "via_npx": true, "available": not npx_path.is_empty(), "path": npx_path}
	return {"command": binary, "args": (spec.get("args", []) as Array).duplicate(), "installed": false, "via_npx": false, "available": false, "path": ""}


static func default_cli_index(provider: Dictionary, resolver: Callable = Callable()) -> int:
	var entries: Array = provider.get("clis", [])
	var first_available := -1
	for i in entries.size():
		var info := resolve_cli(str((entries[i] as Dictionary).get("cli", "")), resolver)
		if bool(info.get("installed", false)):
			return i
		if first_available == -1 and bool(info.get("available", false)):
			first_available = i
	return first_available if first_available >= 0 else 0


static func default_profile_id(provider: Dictionary, cli_id: String) -> String:
	return "%s-%s" % [str(provider.get("id", "agent")), cli_id]


static func default_display_name(provider: Dictionary, cli_id: String) -> String:
	var cli_name := I18n.t(str(cli_spec(cli_id).get("name", cli_id)))
	return "%s · %s" % [I18n.t(str(provider.get("name", ""))), cli_name]


static func build_profile(
	provider: Dictionary,
	cli_id: String = "",
	key_source: String = KEY_SOURCE_LOCAL,
	key_name: String = "",
	model: String = "",
	profile_id: String = "",
	display_name: String = "",
	resolver: Callable = Callable()
) -> Dictionary:
	var entry := provider_cli_entry(provider, cli_id)
	var chosen_cli := str(entry.get("cli", cli_id))
	var spec := cli_spec(chosen_cli)
	var resolved := resolve_cli(chosen_cli, resolver)
	var clean_name := clean_var_name(key_name)
	if clean_name.is_empty():
		clean_name = str(provider.get("default_key_name", entry.get("env_var", "")))
	var args: Array = (resolved.get("args", []) as Array).duplicate()
	var env: Dictionary = (entry.get("extra_env", {}) as Dictionary).duplicate()
	var ref := SecretStore.make_ref(clean_name) if key_source == KEY_SOURCE_LOCAL else "$" + clean_name
	env[str(entry.get("env_var", ""))] = ref
	_apply_model(spec, model.strip_edges(), args, env)
	var final_id := profile_id.strip_edges()
	if final_id.is_empty():
		final_id = default_profile_id(provider, chosen_cli)
	var final_name := display_name.strip_edges()
	if final_name.is_empty():
		final_name = default_display_name(provider, chosen_cli)
	return {
		"id": final_id,
		"display_name": final_name,
		"command": str(resolved.get("command", "")),
		"args": args,
		"env": env,
		"default": false,
	}


static func _apply_model(spec: Dictionary, clean_model: String, args: Array, env: Dictionary) -> void:
	if clean_model.is_empty():
		return
	match str(spec.get("model_mode", "none")):
		"arg":
			args.append(str(spec.get("model_flag", "--model")))
			args.append(clean_model)
		"config_arg":
			var escaped := clean_model.replace("\\", "\\\\").replace("\"", "\\\"")
			args.append(str(spec.get("model_flag", "-c")))
			args.append(str(spec.get("model_format", "model=\"%s\"")) % escaped)
		"env":
			env[str(spec.get("model_env", ""))] = clean_model


static func preview_summary(profile: Dictionary) -> String:
	var cmd_parts: PackedStringArray = [str(profile.get("command", ""))]
	for arg: Variant in profile.get("args", []):
		cmd_parts.append(str(arg))
	var lines: PackedStringArray = ["$ " + " ".join(cmd_parts)]
	var env: Dictionary = profile.get("env", {})
	var keys := env.keys()
	keys.sort()
	for key: Variant in keys:
		lines.append("%s=%s" % [str(key), str(env[key])])
	return "\n".join(lines)
