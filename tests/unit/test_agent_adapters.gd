extends "test_case.gd"
## Adaptadores por agente (m13-04): cuál sale de cada perfil y qué cambia en cada uno.

const AgentAdapters := preload("res://addons/forge_agent/session/agents/agent_adapters.gd")
const ClaudeExtensions := preload("res://addons/forge_agent/extensions/claude_extensions.gd")
const QuotaMonitor := preload("res://addons/forge_agent/core/quota_monitor.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")


func test_for_profile() -> void:
	assert_eq(AgentAdapters.for_profile("npx", PackedStringArray(["-y", "@agentclientprotocol/claude-agent-acp"])).kind, ClaudeExtensions.AGENT_CLAUDE, "Claude por el comando")
	assert_eq(AgentAdapters.for_profile("/agents/agy_acp_server.par", PackedStringArray(["--uid="]), "antigravity-acp").kind, ClaudeExtensions.AGENT_ANTIGRAVITY, "Antigravity")
	assert_eq(AgentAdapters.for_profile("opencode", PackedStringArray(["acp"])).kind, ClaudeExtensions.AGENT_OPENCODE, "OpenCode: genérico con su familia")
	assert_eq(AgentAdapters.for_profile("", PackedStringArray()).kind, ClaudeExtensions.AGENT_OTHER, "sin comando")


func test_for_session_trusts_agent_info() -> void:
	var adapter := AgentAdapters.for_session("/opt/agente", PackedStringArray(), "x", {"name": "antigravity-acp"})
	assert_eq(adapter.kind, ClaudeExtensions.AGENT_ANTIGRAVITY, "el nombre del agente gana sobre el comando")
	var agy_model := SessionModel.new()
	assert_eq(adapter.quota_command(agy_model), "", "agy acp no publica /usage: no se manda (le llegaría al modelo)")
	agy_model.commands = [{"name": "usage"}]
	assert_eq(adapter.quota_command(agy_model), "/usage", "antigravity-acp lo publica: se pide")
	assert_eq(adapter.quota_request(agy_model, "/x/agy_acp_server.par"), {"command": "/usage"}, "publicado: en la sesión")
	agy_model.commands = []
	assert_eq(adapter.quota_request(agy_model, "/usr/bin/agy"), {"program": "/usr/bin/agy", "args": ["usage", "--json"]}, "agy acp: su CLI aparte")
	assert_eq(adapter.quota_request(agy_model, "/x/agy_acp_server.par"), {}, "sin /usage ni agy: nada")
	var codex := AgentAdapters.for_session("npx", PackedStringArray(["codex"]), "", {"name": "@agentclientprotocol/codex-acp"})
	var model := SessionModel.new()
	assert_eq(codex.quota_command(model), "", "Codex sin /status anunciado: nada (se lo pasaría al modelo)")
	model.commands = [{"name": "status"}]
	assert_eq(codex.quota_command(model), "/status", "Codex con /status")


func test_claude_specifics() -> void:
	var claude := AgentAdapters.for_profile("claude", PackedStringArray())
	assert_true(claude.reads_account_from_cli(), "la cuenta sale del CLI")
	assert_eq(claude.api_key_variable(), "ANTHROPIC_API_KEY", "aviso de API key")
	assert_true(claude.session_meta(PackedStringArray()).has("claudeCode"), "_meta propio")
	var generic := AgentAdapters.for_profile("opencode", PackedStringArray())
	assert_eq(generic.session_meta(PackedStringArray()), {}, "el genérico no manda _meta")
	assert_eq(generic.quota_command(SessionModel.new()), "", "ni pide cuota")


func test_antigravity_reads_quota() -> void:
	var quota := QuotaMonitor.new()
	quota.setup(AgentLog.new())
	var text := "### Quota Limits\n- **Gemini Models**\n  - **Weekly Limit Remaining:** 80% remaining (resets Nov 02, 2026, 00:41 UTC)\n  - **Five Hour Limit Remaining:** 90% remaining (resets Oct 29, 2026, 00:09 UTC)\n"
	AgentAdapters.for_session("", PackedStringArray(), "", {"name": "antigravity-acp"}).read_quota(text, quota, SessionModel.new(), "Gemini 3.8 Flash")
	assert_true(quota.has_data(), "ventanas leídas")
	assert_true(absf(quota.utilization(QuotaMonitor.WINDOW_WEEKLY) - 0.2) < 0.001, "semana: 20 % usado")


## Antigravity escribe su skill de run_workflow en <cwd>/skills/ en cada session/new (m18-03): el
## harness avisa una vez por proyecto, y nada si no está o con otro agente.
func test_antigravity_skills_notice_once() -> void:
	const SessionController := preload("res://addons/forge_agent/session/session_controller.gd")
	const ChatEntry := preload("res://addons/forge_agent/session/chat_entry.gd")
	var dir := ProjectSettings.globalize_path(temp_dir("agy_skills"))
	OS.execute("rm", ["-rf", dir.path_join("skills")])
	var antigravity := AgentAdapters.for_profile("/agents/agy_acp_server.par", PackedStringArray(), "antigravity-acp")
	assert_eq(antigravity.notice_after_session(dir), "", "sin la skill, nada")
	DirAccess.make_dir_recursive_absolute(dir.path_join("skills/system/run-workflow"))
	FileAccess.open(dir.path_join("skills/system/run-workflow/SKILL.md"), FileAccess.WRITE).store_string("---\nname: run-workflow\n---\n")
	assert_true(antigravity.notice_after_session(dir).contains("skills/system/run-workflow/SKILL.md"), "con la skill, el aviso la nombra")
	assert_eq(AgentAdapters.for_profile("npx", PackedStringArray(["-y", "@agentclientprotocol/claude-agent-acp"])).notice_after_session(dir), "", "otro agente: nada")
	var model := SessionModel.new()
	var controller := SessionController.new()
	controller.setup(model, AgentLog.new(), dir)
	controller.adapter = antigravity
	var seen := {}
	controller.notice_seen = func(key: String) -> bool:
		var was := seen.has(key)
		seen[key] = true
		return was
	controller.call(&"_notice_after_session")
	controller.call(&"_notice_after_session")
	var notices := model.entries().filter(func(entry: ChatEntry) -> bool: return entry.kind == ChatEntry.EntryKind.NOTICE and entry.text.contains("run_workflow"))
	assert_eq(notices.size(), 1, "una sola vez por proyecto")
	assert_eq((notices[0] as ChatEntry).level, ChatEntry.NoticeLevel.WARNING, "como advertencia")
	OS.execute("rm", ["-rf", dir.path_join("skills")])


## Claude: la cuota antes del primer turno sale de `claude -p /usage` aparte, solo hasta tener datos.
func test_claude_quota_from_cli() -> void:
	var adapter := AgentAdapters.for_profile("npx", PackedStringArray(["-y", "@agentclientprotocol/claude-agent-acp"]))
	var how := adapter.quota_request(SessionModel.new(), "npx")
	if preload("res://addons/forge_agent/extensions/claude_cli.gd").find().is_empty():
		assert_eq(how, {}, "sin el CLI de Claude: nada")
		return
	assert_true(how.args.has("/usage") and how.args.has("--no-session-persistence"), "su CLI, sin dejar sesión: %s" % [how])
	assert_true(how.get("until_data", false), "solo hasta que lleguen los usage_update")
