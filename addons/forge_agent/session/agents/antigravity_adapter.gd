@tool
extends "agent_adapter.gd"
## Google Antigravity: no manda la cuota en usage_update; el `/usage` de antigravity-acp la dice por
## grupo de modelos, sin gastar tokens (m11-13).

const QuotaMonitor := preload("../../core/quota_monitor.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
## Su skill de run_workflow: el harness de antigravity-acp (1.4.3) la escribe en <cwd>/skills/ en cada
## session/new. No se puede evitar desde afuera: el adapter no pasa materialized_skills_dir y no hay
## opción ni variable para eso, y el cwd de la sesión tiene que ser el proyecto (m18-03).
const SYSTEM_SKILL := "skills/system/run-workflow/SKILL.md"


func _init() -> void:
	kind = ClaudeExtensions.AGENT_ANTIGRAVITY


## Solo si lo publica: `agy acp` no tiene `/usage` y le llega al modelo como un pedido más (12–50 s y
## tokens después de cada turno); el antigravity-acp del registro sí lo tiene, local y sin tokens.
func quota_command(model: RefCounted) -> String:
	var commands: Array = model.get(&"commands")
	return "/usage" if commands.any(func(command: Variant) -> bool: return command is Dictionary and command.get("name") == "usage") else ""


## `agy acp` no tiene `/usage`, pero su CLI sí: `agy usage --json`, local y sin tokens (~3 s).
func quota_process(command: String) -> Dictionary:
	return {"program": command, "args": ["usage", "--json"]} if command.get_file().get_basename() == "agy" else {}


## El texto de `/usage` (antigravity-acp) o el JSON de `agy usage --json`.
func read_quota(text: String, quota: RefCounted, _model: RefCounted, model_name: String) -> void:
	var groups := QuotaMonitor.parse_antigravity_json(text) if text.begins_with("{") else QuotaMonitor.parse_antigravity_usage(text)
	quota.call(&"observe_windows", QuotaMonitor.antigravity_windows(groups, model_name), text, groups)


func model_changed(quota: RefCounted, model_name: String) -> void:
	quota.call(&"select_antigravity_model", model_name)


func api_key_variable() -> String:
	return "GEMINI_API_KEY"


## antigravity-acp guarda su login (antigravity-acp/acp_token.json) bajo GEMINI_HOME, o ~/.gemini.
## El token no trae el email.
func account_variable() -> String:
	return "GEMINI_HOME"


func default_account_dir() -> String:
	return "~/.gemini"


func notice_after_session(cwd: String) -> String:
	if not FileAccess.file_exists(cwd.path_join(SYSTEM_SKILL)):
		return ""
	return I18n.t("Antigravity wrote %s in the project when the session opened: it is its own run_workflow skill, and it writes it again in every session. You can delete it, but it comes back. Add skills/system/ to .gitignore so it is not committed. See Troubleshooting in the wiki.") % SYSTEM_SKILL
