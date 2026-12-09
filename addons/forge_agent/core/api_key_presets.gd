@tool
extends RefCounted
## Presets de proveedores conocidos por API key para Settings → Agentes.
## Nunca guarda claves literales: cada perfil referencia una variable del entorno (`$VAR`).

const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")

const ENV_NAME := "^[A-Za-z_][A-Za-z0-9_]*$"

const PRESETS: Array[Dictionary] = [
	{
		"id": "google-ai-studio",
		"name": "Google AI Studio (Gemini)",  # i18n
		"command": "npx",
		"args": ["-y", "@google/gemini-cli", "--acp"],
		"env_var": "GEMINI_API_KEY",
		"extra_env": {},
		"model_mode": "arg",
		"model_flag": "--model",
		"model_placeholder": "gemini-2.5-pro",
		"needs": "Node.js (npx) and a Google AI Studio API key in $GEMINI_API_KEY.",  # i18n
	},
	{
		"id": "anthropic-api",
		"name": "Anthropic API (Claude Code)",  # i18n
		"command": "npx",
		"args": ["-y", "@agentclientprotocol/claude-agent-acp"],
		"env_var": "ANTHROPIC_API_KEY",
		"extra_env": {},
		"model_mode": "env",
		"model_env": "ANTHROPIC_MODEL",
		"model_placeholder": "claude-sonnet-4-6",
		"needs": "Node.js (npx) and an Anthropic API key in $ANTHROPIC_API_KEY.",  # i18n
	},
	{
		"id": "openai-api",
		"name": "OpenAI API (Codex)",  # i18n
		"command": "npx",
		"args": ["-y", "@agentclientprotocol/codex-acp"],
		"env_var": "OPENAI_API_KEY",
		"extra_env": {},
		"model_mode": "config_arg",
		"model_flag": "-c",
		"model_format": "model=\"%s\"",
		"model_placeholder": "gpt-5.4",
		"needs": "Node.js (npx) and an OpenAI API key in $OPENAI_API_KEY.",  # i18n
	},
	{
		"id": "openrouter-claude",
		"name": "OpenRouter (Claude Code)",  # i18n
		"command": "npx",
		"args": ["-y", "@agentclientprotocol/claude-agent-acp"],
		"env_var": "ANTHROPIC_AUTH_TOKEN",
		"default_source_var": "OPENROUTER_API_KEY",
		"extra_env": {"ANTHROPIC_BASE_URL": "https://openrouter.ai/api", "ANTHROPIC_API_KEY": ""},
		"model_mode": "env",
		"model_env": "ANTHROPIC_MODEL",
		"model_placeholder": "anthropic/claude-sonnet-4",
		"needs": "Node.js (npx) and an OpenRouter API key in $OPENROUTER_API_KEY.",  # i18n
	},
	{
		"id": "deepseek-claude",
		"name": "DeepSeek API (Claude Code)",  # i18n
		"command": "npx",
		"args": ["-y", "@agentclientprotocol/claude-agent-acp"],
		"env_var": "ANTHROPIC_AUTH_TOKEN",
		"default_source_var": "DEEPSEEK_API_KEY",
		"extra_env": {"ANTHROPIC_BASE_URL": "https://api.deepseek.com/anthropic", "ANTHROPIC_API_KEY": ""},
		"model_mode": "env",
		"model_env": "ANTHROPIC_MODEL",
		"model_placeholder": "deepseek-chat",
		"needs": "Node.js (npx) and a DeepSeek API key in $DEEPSEEK_API_KEY.",  # i18n
	},
	{
		"id": "opencode-openrouter",
		"name": "OpenRouter (OpenCode)",  # i18n
		"command": "opencode",
		"args": ["acp"],
		"env_var": "OPENROUTER_API_KEY",
		"extra_env": {},
		"model_mode": "none",
		"needs": "OpenCode installed in PATH and an OpenRouter API key in $OPENROUTER_API_KEY.",  # i18n
	},
]

static var _env_regex := RegEx.create_from_string(ENV_NAME)
static var _digit_regex := RegEx.create_from_string("[0-9]")


static func clean_var_name(raw: String) -> String:
	return raw.strip_edges().trim_prefix("$")


static func source_var_of(preset: Dictionary) -> String:
	return str(preset.get("default_source_var", preset.get("env_var", "")))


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
	if looks_like_key(clean) or _env_regex.search(clean) == null:
		return I18n.t("Enter the name of an environment variable (for example GEMINI_API_KEY), not the key itself.")
	return ""


static func unique_id(base: String, existing_ids: PackedStringArray) -> String:
	if not existing_ids.has(base):
		return base
	var index := 2
	while existing_ids.has("%s-%d" % [base, index]):
		index += 1
	return "%s-%d" % [base, index]


static func build_profile(preset: Dictionary, source_var: String = "", model: String = "", profile_id: String = "", display_name: String = "") -> Dictionary:
	var clean_var := clean_var_name(source_var)
	if clean_var.is_empty():
		clean_var = source_var_of(preset)
	var clean_model := model.strip_edges()
	var args: Array = (preset.get("args", []) as Array).duplicate()
	var env: Dictionary = (preset.get("extra_env", {}) as Dictionary).duplicate()
	env[str(preset.get("env_var", ""))] = "$" + clean_var
	if not clean_model.is_empty():
		match str(preset.get("model_mode", "none")):
			"arg":
				args.append(str(preset.get("model_flag", "--model")))
				args.append(clean_model)
			"config_arg":
				var escaped := clean_model.replace("\\", "\\\\").replace("\"", "\\\"")
				args.append(str(preset.get("model_flag", "-c")))
				args.append(str(preset.get("model_format", "model=\"%s\"")) % escaped)
			"env":
				env[str(preset.get("model_env", ""))] = clean_model
	var final_id := profile_id.strip_edges()
	if final_id.is_empty():
		final_id = str(preset.get("id", "agent"))
	var final_name := display_name.strip_edges()
	if final_name.is_empty():
		final_name = I18n.t(str(preset.get("name", final_id)))
	return {
		"id": final_id,
		"display_name": final_name,
		"command": str(preset.get("command", "")),
		"args": args,
		"env": env,
		"default": false,
	}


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
