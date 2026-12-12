extends "test_case.gd"
## QuotaMonitor (spec §10.1, D22): fuentes, estados, umbrales, hora de reinicio y backoff.

const QuotaMonitor := preload("res://addons/forge_agent/core/quota_monitor.gd")
const QuotaRing := preload("res://addons/forge_agent/ui/dock/quota_ring.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")

const NOW := 1792560000  # unix fijo para los tests

var _clock: Array[int] = [NOW]


func _monitor() -> QuotaMonitor:
	var monitor := QuotaMonitor.new()
	monitor.setup(AgentLog.new())
	monitor.now_provider = func() -> int: return _clock[0]
	return monitor


## usage_update como lo manda el agente falso (forma real de claude-agent-acp 0.94, D22).
func _update(five_hour: float, seven_day: float, status: String = "allowed", resets_in: int = 3600) -> Dictionary:
	return {"sessionUpdate": "usage_update", "used": 1000, "size": 200000, "_meta": {"_claude/rateLimit": {
		"status": status, "rateLimitType": "five_hour", "resetsAt": float(NOW + resets_in), "isUsingOverage": false,
		"unifiedWindows": {"five_hour": {"utilization": five_hour, "resetsAt": float(NOW + resets_in)}, "seven_day": {"utilization": seven_day, "resetsAt": float(NOW + 5 * 86400)}}}}}


func _quota_entries(monitor: QuotaMonitor) -> Array:
	return monitor.agent_log.entries().filter(func(entry: Dictionary) -> bool: return entry.channel == AgentLog.CH_QUOTA)


func test_patterns_file() -> void:
	var patterns := QuotaMonitor.load_patterns(QuotaMonitor.PATTERNS_PATH)
	assert_true(patterns.size() >= 8, "carga los patrones del archivo editable")


func test_usage_update_and_states() -> void:
	var monitor := _monitor()
	monitor.observe_update({"sessionUpdate": "usage_update", "used": 1200, "size": 200000})
	assert_eq(monitor.state, QuotaMonitor.QuotaState.UNKNOWN, "sin _meta: desconocido")
	assert_false(monitor.has_data(), "sin datos de cuota")
	monitor.observe_update(_update(0.63, 0.47))
	assert_eq(monitor.state, QuotaMonitor.QuotaState.NORMAL, "63 %: normal")
	assert_eq(monitor.utilization("five_hour"), 0.63, "ventana actual")
	assert_eq(monitor.resets_at("seven_day"), NOW + 5 * 86400, "reinicio semanal")
	assert_eq(monitor.describe_window("five_hour"), "Window 37 % left · resets in 1 h", "texto de la ventana")
	var summary := str(_quota_entries(monitor)[1].message)
	assert_true(summary.contains("five_hour 63 % until") and summary.contains("seven_day 47 % until"), "log con las ventanas: " + summary)
	monitor.observe_update(_update(0.5, 0.8))
	assert_eq(monitor.state, QuotaMonitor.QuotaState.WARNING, "la semanal al 80 % avisa")
	monitor.observe_update(_update(0.91, 0.8, "allowed_warning"))
	assert_eq(monitor.state, QuotaMonitor.QuotaState.PAUSE_SCHEDULED, "91 %: pausa programada")
	assert_eq(monitor.pause_resets_at(), NOW + 3600, "la pausa espera el reinicio de la ventana más llena")
	assert_true(monitor.rule_text().contains("pauses when the current task or turn finishes"), "regla activa: " + monitor.rule_text())
	monitor.configure(0.75, 0.9, false)
	assert_eq(monitor.state, QuotaMonitor.QuotaState.WARNING, "pausa desactivada: solo aviso")
	monitor.configure(0.95, 0.99, true)
	assert_eq(monitor.state, QuotaMonitor.QuotaState.NORMAL, "umbrales configurables")
	var transitions := _quota_entries(monitor).filter(func(entry: Dictionary) -> bool: return str(entry.message).begins_with("quota state"))
	assert_true(transitions.size() >= 4, "cada cambio de estado se loguea (%d)" % transitions.size())


func test_limit_with_reset() -> void:
	var monitor := _monitor()
	monitor.observe_update(_update(0.9, 0.4))
	# El agente falso manda primero la cuota "rejected" y después el texto y el error.
	monitor.observe_update(_update(1.0, 0.5, "rejected", 120))
	assert_eq(monitor.state, QuotaMonitor.QuotaState.LIMITED, "status rejected: limitado")
	assert_eq(monitor.limited_until, NOW + 120, "hasta el resetsAt de la cuota")
	assert_true(monitor.observe_agent_text("You've hit your limit · resets 3pm (America/Argentina/Buenos_Aires)"), "prefijo del SDK")
	assert_eq(monitor.limited_until, NOW + 120, "el resetsAt exacto le gana a la hora redondeada del texto")
	assert_true(monitor.observe_prompt_error({"code": -32603, "message": "Internal error: You've hit your limit", "data": {"errorKind": "rate_limit"}}), "error del prompt")
	assert_eq(monitor.seconds_until_retry(), 120, "cuenta regresiva")
	assert_false(monitor.retry_due(), "todavía no")
	_clock[0] = NOW + 121
	assert_true(monitor.retry_due(), "llegó la hora")
	monitor.observe_turn_ok()
	assert_eq(monitor.state, QuotaMonitor.QuotaState.PAUSE_SCHEDULED, "al volver, recalcula con lo último informado")
	_clock[0] = NOW


func test_limit_without_reset_backoff() -> void:
	var monitor := _monitor()
	assert_true(monitor.observe_prompt_error({"code": -32603, "message": "Internal error", "data": {"errorKind": "rate_limit"}}), "errorKind rate_limit")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.LIMITED, "limitado")
	assert_eq(monitor.limited_until, 0, "sin hora de reinicio")
	assert_eq(monitor.seconds_until_retry(), 5 * 60, "primer intento a los 5 min")
	var expected: Array[int] = [10, 20, 60, 60]
	for minutes: int in expected:
		monitor.note_retry()
		monitor.observe_prompt_error({"code": -32603, "message": "Internal error", "data": {"errorKind": "rate_limit"}})
		assert_eq(monitor.seconds_until_retry(), minutes * 60, "backoff de %d min" % minutes)
	monitor.observe_turn_ok()
	assert_eq(monitor.state, QuotaMonitor.QuotaState.UNKNOWN, "sin datos de ventanas: desconocido")
	monitor.observe_prompt_error({"code": -32603, "message": "Internal error", "data": {"errorKind": "rate_limit"}})
	assert_eq(monitor.seconds_until_retry(), 5 * 60, "el backoff vuelve a empezar")
	assert_false(monitor.observe_prompt_error({"code": -32603, "message": "Internal error: boom"}), "otro error no es límite")
	assert_true(str(_quota_entries(monitor)[0].message).contains("(limit)"), "marca el de límite")


func test_limit_text() -> void:
	var monitor := _monitor()
	assert_false(monitor.observe_agent_text("Listo, agregué el nodo."), "texto normal")
	assert_false(monitor.observe_agent_text("Agregué rate limiting al cliente de red: ya no llega al usage limit."), "no confunde prosa")
	assert_true(monitor.observe_agent_text("Texto previo\nClaude AI usage limit reached|1792600000"), "formato viejo, en cualquier línea")
	assert_eq(monitor.limited_until, 1792600000, "hora del formato viejo")


func test_parse_reset_time() -> void:
	var offset := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local_midnight := NOW + offset - posmod(NOW + offset, 86400) - offset
	var local_hour := posmod(NOW + offset, 86400) / 3600
	var later := posmod(local_hour + 2, 24)
	var expected := local_midnight + later * 3600 + (86400 if later < local_hour + 2 else 0)
	assert_eq(QuotaMonitor.parse_reset_time("You've hit your limit · resets %02d:00" % later, NOW), expected, "HH:MM, dentro de 2 h")
	var hour12 := later % 12
	var text12 := "resets %d%s (UTC)" % [12 if hour12 == 0 else hour12, "pm" if later >= 12 else "am"]
	assert_eq(QuotaMonitor.parse_reset_time(text12, NOW), expected, "formato am/pm: " + text12)
	var earlier := posmod(local_hour - 1, 24)
	var tomorrow := QuotaMonitor.parse_reset_time("reinicia a las %d:30" % earlier, NOW)
	assert_true(tomorrow > NOW and tomorrow - NOW <= 86400, "una hora que ya pasó es mañana")
	assert_eq(QuotaMonitor.parse_reset_time("Claude AI usage limit reached|1792600000", NOW), 1792600000, "unix")
	assert_eq(QuotaMonitor.parse_reset_time("You've hit your limit", NOW), 0, "sin hora")


func test_format_duration() -> void:
	assert_eq(QuotaMonitor.format_duration(35), "35 s", "segundos")
	assert_eq(QuotaMonitor.format_duration(4 * 60 + 10), "4 min", "minutos")
	assert_eq(QuotaMonitor.format_duration(2 * 3600 + 10 * 60), "2 h 10 min", "horas")
	assert_eq(QuotaMonitor.format_duration(3 * 86400), "3 days", "días")


## El `/usage` real de Antigravity 1.4.3 (2026-10-28).
const AGY_USAGE := """### Session Usage
- **Session total:** data not available yet

### Quota Limits
- **Gemini Models**
  *(Models within this group: Gemini Flash, Gemini Pro)*
  - **Weekly Limit Remaining:** 86% remaining (resets Nov 02, 2026, 00:41 UTC)
  - **Five Hour Limit Remaining:** 100% remaining (resets Oct 29, 2026, 00:09 UTC)
- **Claude and GPT models**
  *(Models within this group: Claude Opus, Claude Sonnet, GPT-OSS)*
  - **Weekly Limit Remaining:** 100% remaining (resets Nov 04, 2026, 19:10 UTC)
  - **Five Hour Limit Remaining:** 100% remaining (resets Oct 29, 2026, 00:10 UTC)
- **Gemini 4 Argon**
  *(For paid Pro plans, Argon quota is separate.)*
  - **Gemini 4 Argon Weekly Limit:** 59% remaining (resets Nov 02, 2026, 20:04 UTC)
"""


func test_antigravity_usage() -> void:
	var groups := QuotaMonitor.parse_antigravity_usage(AGY_USAGE)
	assert_eq(groups.keys(), ["Gemini Models", "Claude and GPT models", "Gemini 4 Argon"], "tres grupos")
	var gemini: Dictionary = groups["Gemini Models"]
	assert_true(absf(gemini.seven_day.utilization - 0.14) < 0.001, "86 % restante = 14 % usado")
	assert_eq(gemini.five_hour.utilization, 0.0, "100 % restante")
	assert_eq(gemini.seven_day.resets_at, Time.get_unix_time_from_datetime_string("2026-11-02T00:41:00"), "reinicio en UTC")
	assert_eq(groups["Gemini 4 Argon"].keys(), ["seven_day"], "Argon solo trae la semana")

	var flash := QuotaMonitor.antigravity_windows(groups, "Gemini 3.8 Flash")
	assert_true(absf(flash.seven_day.utilization - 0.14) < 0.001, "Flash usa el grupo de Gemini")
	var argon := QuotaMonitor.antigravity_windows(groups, "Gemini 4 Argon")
	assert_true(absf(argon.seven_day.utilization - 0.41) < 0.001, "Argon: su propia semana")
	assert_eq(argon.five_hour, gemini.five_hour, "Argon: las 5 h del grupo de Gemini")
	assert_eq(QuotaMonitor.antigravity_windows(groups, "Claude Opus 5.5").seven_day.resets_at, Time.get_unix_time_from_datetime_string("2026-11-04T19:10:00"), "Claude va con GPT")
	assert_true(QuotaMonitor.parse_antigravity_usage("ok").is_empty(), "sin cuota, vacío")
	# `agy usage --json` (agy 1.5.23): lo mismo que el /usage en texto; un bucket disabled no cuenta.
	var agy_json := '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.37,"reset_time":"2026-12-08T22:15:52Z"},{"window":"5h","remaining_fraction":0.62,"reset_time":"2026-12-03T18:25:27Z"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0,"reset_time":"2026-12-05T08:54:47Z"},{"window":"5h","disabled":true,"remaining_fraction":1}]}]}}}'
	var from_json := QuotaMonitor.parse_antigravity_json(agy_json)
	assert_true(absf(from_json["Gemini Models"].seven_day.utilization - 0.63) < 0.001, "37 % libre = 63 % usado")
	assert_eq(from_json["Gemini Models"].five_hour.resets_at, Time.get_unix_time_from_datetime_string("2026-12-03T18:25:27"), "reinicio en UTC")
	assert_eq(from_json["Claude and GPT models"].keys(), ["seven_day"], "el bucket disabled no cuenta")
	assert_eq(from_json["Claude and GPT models"].seven_day.utilization, 1.0, "agotada")
	assert_true(QuotaMonitor.parse_antigravity_json("no json").is_empty(), "basura: vacío")

	var monitor := _monitor()
	monitor.observe_windows(argon, AGY_USAGE, groups)
	assert_true(monitor.has_data(), "las ventanas de /usage cuentan como datos")
	assert_true(absf(monitor.utilization(QuotaMonitor.WINDOW_WEEKLY) - 0.41) < 0.001, "semana")
	var group_lines := monitor.describe_groups()
	assert_eq(group_lines.size(), 2, "Argon ya son los anillos: quedan Gemini y Claude: %s" % [group_lines])
	assert_true(group_lines[0].begins_with("Gemini Models: ") and group_lines[0].contains("Week 86 % left"), "detalle de Gemini: " + group_lines[0])
	var ring := QuotaRing.new()
	ring.setup(monitor, Color.WHITE)
	var tooltip := ring.describe()
	assert_true(tooltip.contains("Gemini Models:") and tooltip.contains("Claude and GPT models:") and not tooltip.contains("Gemini 4 Argon:"), "el tooltip lista los otros grupos")
	ring.free()
	monitor.select_antigravity_model("Gemini 3.8 Flash")
	assert_true(absf(monitor.utilization(QuotaMonitor.WINDOW_WEEKLY) - 0.14) < 0.001, "cambiar de modelo actualiza los anillos con su grupo")
	assert_false(" ".join(monitor.describe_groups()).contains("Gemini Models"), "el grupo en uso ya son los anillos: no se repite")
	assert_eq(monitor.describe_groups().size(), 2, "los otros dos grupos siguen")
	monitor.observe_windows({}, "nada")
	assert_true(monitor.has_data(), "una respuesta sin ventanas no borra las anteriores")


## usage_update real de claude-agent-acp 0.106 con un perfil que tiene Fable (m12-55): la semana de
## Fable llega como `seven_day_overage_included` y el modelo que contestó, en `_claude/model`.
func _fable_update(fable: float, model: String) -> Dictionary:
	return {"sessionUpdate": "usage_update", "used": 40931, "size": 1000000, "_meta": {
		"_claude/rateLimit": {"status": "allowed", "resetsAt": float(NOW + 3600), "rateLimitType": "five_hour",
			"overageStatus": "rejected", "overageDisabledReason": "org_level_disabled", "isUsingOverage": false,
			"unifiedWindows": {
				"five_hour": {"utilization": 0.25, "resetsAt": float(NOW + 3600), "status": "allowed"},
				"seven_day": {"utilization": 0.53, "resetsAt": float(NOW + 4 * 86400), "status": "allowed"},
				"seven_day_overage_included": {"utilization": fable, "resetsAt": float(NOW + 2 * 86400), "status": "allowed"}}},
		"_claude/model": model}}


func _ring_rows(monitor: QuotaMonitor) -> Array:
	var ring := QuotaRing.new()
	ring.setup(monitor, Color.WHITE)
	var rows := ring.hint_rows().filter(func(row: Dictionary) -> bool: return row.kind == "bar")
	rows.append({"kind": "text", "label": ring.describe()})
	ring.free()
	return rows


func test_model_weekly_windows() -> void:
	var monitor := _monitor()
	monitor.observe_update(_fable_update(0.95, "claude-fable-5-1"))
	assert_eq(monitor.active_model, "claude-fable-5-1", "el modelo sale del _meta")
	assert_eq(monitor.model_windows(), PackedStringArray(["seven_day_overage_included"]), "la semana de Fable")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.PAUSE_SCHEDULED, "con Fable, su semana al 95 % programa la pausa aunque la general esté al 53 %")
	assert_eq(monitor.weekly_window(), "seven_day_overage_included", "el anillo de adentro muestra la de Fable, la más llena")
	assert_eq(monitor.pause_resets_at(), NOW + 2 * 86400, "la pausa espera el reinicio de la semana de Fable")
	assert_eq(monitor.describe_window("seven_day_overage_included"), "Week · Fable 5 % left · resets in 2 days", "con su nombre")
	var labels: Array = _ring_rows(monitor).map(func(row: Dictionary) -> String: return row.label)
	assert_eq(labels.slice(0, 3), ["Window", "Week", "Week · Fable · ring"], "panel: la semana de Fable es el anillo · %s" % [labels])
	# Con Opus, la semana de Fable no limita: se ve en gris y no cuenta para el aviso ni la pausa.
	monitor.observe_update(_fable_update(0.95, "claude-opus-5-5"))
	assert_eq(monitor.state, QuotaMonitor.QuotaState.NORMAL, "con Opus cuenta la semana general (53 %)")
	assert_eq(monitor.weekly_window(), QuotaMonitor.WINDOW_WEEKLY, "anillo de adentro: la general")
	assert_true(absf(monitor.max_utilization() - 0.53) < 0.001, "máximo sin la de Fable: %s" % monitor.max_utilization())
	var rows := _ring_rows(monitor)
	assert_eq(rows[2].label, "Week · Fable (another model)", "la de Fable sigue en el panel")
	assert_eq(rows[2].color, preload("res://addons/forge_agent/ui/agent_theme.gd").MUTED, "en gris")
	assert_eq(rows[1].label, "Week · ring", "la general (53 %) es el anillo: le gana a la ventana (25 %)")
	assert_true(str(rows[-1].label).contains("Week · Fable 5 % left · resets in 2 days (another model)"), "y en el texto: " + str(rows[-1].label))
	# El selector cambia cuál cuenta antes del próximo turno.
	monitor.select_model("Fable 5.1")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.PAUSE_SCHEDULED, "elegir Fable en el selector")
	monitor.select_model("Default (recommended)")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.NORMAL, "el default (Opus) no la cuenta")
	# Sin ventanas por modelo, el panel es el de siempre.
	var plain := _monitor()
	plain.observe_update(_update(0.3, 0.4))
	assert_true(plain.model_windows().is_empty(), "sin semanas por modelo")
	assert_eq(_ring_rows(plain).size(), 3, "dos barras y el texto, sin lugar extra")


func test_opus_window_from_rate_limit_type() -> void:
	var monitor := _monitor()
	var update := _update(0.2, 0.3)
	update._meta["_claude/rateLimit"].merge({"rateLimitType": "seven_day_opus", "utilization": 0.82, "resetsAt": float(NOW + 86400), "status": "allowed_warning"}, true)
	update._meta["_claude/model"] = "claude-opus-5-5"
	monitor.observe_update(update)
	assert_eq(monitor.model_windows(), PackedStringArray(["seven_day_opus"]), "la semana de Opus llega como rateLimitType")
	assert_eq(monitor.weekly_window(), "seven_day_opus", "y con Opus es la de adentro")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.WARNING, "82 %: aviso")
	assert_eq(QuotaMonitor.window_label("seven_day_opus"), "Week · Opus", "nombre")


## `/status` de `codex-acp` (CodexCommands.ts) y errores de Codex, Copilot, Cursor y OpenCode (m11-20).
const CODEX_STATUS := """**Model:** gpt-5-codex  
**Directory:** /workspace  
**Approval:** on-request  
**Sandbox:** workspace-write  
**Account:** ChatGPT pro (dev@example.com)  
**Session:** `019a0000-0000-7000-8000-000000000001`  
  
**Token usage:** 12.4K total  (1.2K input + 10.0K cached input, 1.2K output)  
**Context window:** 6% used (12.4K used / 200.0K)  
**codex 5h limit:** 82% left (resets 18:30)  
**codex Weekly limit:** 64% left (resets 12:00 on 3 Nov)
"""


func test_codex_and_other_agents_quota() -> void:
	var groups := QuotaMonitor.parse_codex_status(CODEX_STATUS, NOW)
	assert_eq(groups.keys(), ["codex"], "grupo codex del /status")
	var win := QuotaMonitor.codex_windows(groups, "gpt-5-codex")
	assert_true(absf(win.five_hour.utilization - 0.18) < 0.001, "82 % left = 18 % usado")
	assert_true(absf(win.seven_day.utilization - 0.36) < 0.001, "64 % left = 36 % usado")
	assert_true(win.five_hour.resets_at > NOW, "reinicio de 5 h hoy o mañana")
	assert_true(win.seven_day.resets_at > NOW, "reinicio semanal el 3 Nov")
	var account := QuotaMonitor.parse_codex_account(CODEX_STATUS)
	assert_eq(account, {"email": "dev@example.com", "org": "", "plan": "pro", "method": "ChatGPT"}, "cuenta leída de /status")

	var cli_bars := " │ 5h limit:      [████████████░░░░░░░░]  40% left (resets 16:10)      │\n │ Weekly limit:  [████████████████░░░░]  80% left (resets 02:12 on Nov 22) │"
	var cli_win := QuotaMonitor.codex_windows(QuotaMonitor.parse_codex_status(cli_bars, NOW))
	assert_true(absf(cli_win.five_hour.utilization - 0.60) < 0.001, "barra CLI 5h")
	assert_true(absf(cli_win.seven_day.utilization - 0.20) < 0.001, "barra CLI semanal")

	var monitor := _monitor()
	assert_true(monitor.observe_prompt_error({"code": -32603, "message": "Request failed", "data": {"type": "usageLimitExceeded"}}), "Codex usageLimitExceeded")
	monitor.observe_turn_ok()
	assert_true(monitor.observe_prompt_error({"code": -32603, "message": "HTTP 429: user_model_rate_limited"}), "Copilot/Cursor user_model_rate_limited")
	monitor.observe_turn_ok()
	assert_true(monitor.observe_agent_text("Upgrade your plan to continue using this model."), "Cursor límite de plan")
	monitor.observe_turn_ok()

	# OpenCode: reintento programado en session_info_update (_meta["opencode/retry"]).
	monitor.observe_session_info({"sessionUpdate": "session_info_update", "_meta": {"opencode/retry": {
		"attempt": 1, "nextRetryAt": "2026-10-28T20:00:00Z", "error": {"type": "rate_limit_error", "message": "Rate limit reached"}
	}}})
	assert_eq(monitor.state, QuotaMonitor.QuotaState.LIMITED, "OpenCode retry entra en limitado")
	assert_eq(monitor.limited_until, Time.get_unix_time_from_datetime_string("2026-10-28T20:00:00"), "hasta nextRetryAt")
	monitor.observe_session_info({"sessionUpdate": "session_info_update", "_meta": {"opencode/retry": null}})
	assert_eq(monitor.state, QuotaMonitor.QuotaState.UNKNOWN, "OpenCode retry null sale de limitado")


## El reintento real de OpenCode (provider.rate-limit, 429) y los códigos de error solo en errores:
## en la prosa del agente (hablando de código que los maneja) no marcan límite.
func test_opencode_payload_and_codes_only_in_errors() -> void:
	var monitor := _monitor()
	monitor.observe_session_info({"sessionUpdate": "session_info_update", "_meta": {"opencode/retry": {
		"attempt": 1, "error": {"type": "provider.rate-limit", "message": "Rate limit exceeded", "status": 429}
	}}})
	assert_eq(monitor.state, QuotaMonitor.QuotaState.LIMITED, "payload real de OpenCode")
	monitor.observe_session_info({"sessionUpdate": "session_info_update", "_meta": {"opencode/retry": null}})
	assert_false(monitor.observe_agent_text("Si la API devuelve insufficient_quota o rateLimitExceeded, reintentamos."), "prosa con códigos no limita")
	assert_true(monitor.observe_prompt_error({"code": -32603, "message": "Error: insufficient_quota"}), "el mismo código en un error sí")


## /status de Codex con el locale en español, grupos con espacios y el límite de gasto del asiento.
func test_codex_status_locale_and_spend() -> void:
	var text := "**codex 5h limit:** 82% left (resets 24:05)\n**codex Weekly limit:** 64% left (resets 12:00 on 3 dic.)\n**codex Individual spend limit:** 10% left (resets 1 dic.)\n**Codex Spark 5h limit:** 50% left (resets 18:30)"
	var groups := QuotaMonitor.parse_codex_status(text, NOW)
	assert_true(groups.has("Codex Spark"), "grupo con espacios: %s" % [groups.keys()])
	var week: Dictionary = groups.get("codex", {}).get(QuotaMonitor.WINDOW_WEEKLY, {})
	assert_true(absf(float(week.get("utilization", 0.0)) - 0.36) < 0.001, "el spend limit no pisa la semanal")
	assert_true(int(week.get("resets_at", 0)) - NOW > 86400, "3 dic. es una fecha, no una hora de hoy")
	var current: Dictionary = groups.get("codex", {}).get(QuotaMonitor.WINDOW_CURRENT, {})
	assert_true(int(current.get("resets_at", 0)) > NOW, "24:05 se lee como 00:05")


## m11-100: al abrir, la cuota que se vio la vez anterior, vieja hasta que el agente informa.
func test_restore_saved_quota() -> void:
	const AccountQuotaBook := preload("res://addons/forge_agent/core/account_quota_book.gd")
	var book := AccountQuotaBook.new()
	book.path = "user://test_account_quota_restore.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(book.path))
	book.now_provider = func() -> int: return _clock[0]
	var seen := _monitor()
	seen.observe_update(_update(0.5, 0.6))
	book.record("claude", "", seen)
	var saved := book.lookup("claude", "")
	assert_eq(float(saved.windows.seven_day.utilization), 0.6, "guarda las ventanas")

	_clock[0] = NOW + 2 * 3600  # la de 5 h ya se reinició; la semanal no
	var monitor := _monitor()
	monitor.restore_saved(saved.windows, int(saved.at))
	assert_true(monitor.has_data() and monitor.is_stale(), "la muestra, como vieja")
	assert_eq(monitor.utilization("five_hour"), 0.0, "la ventana reiniciada va en 0 %")
	assert_eq(monitor.utilization("seven_day"), 0.6, "la semanal, como se vio")
	assert_eq(monitor.stale_for(), 2 * 3600, "de hace 2 h")
	assert_eq(monitor.state, QuotaMonitor.QuotaState.UNKNOWN, "vieja: no avisa ni pausa")
	assert_true(QuotaRing.stale_text(monitor).contains("2 h"), "el anillo dice de cuándo es: " + QuotaRing.stale_text(monitor))
	book.record("claude", "", monitor)
	assert_eq(int(book.lookup("claude", "").at), NOW, "lo restaurado no se anota como visto ahora")

	var high := _monitor()
	high.restore_saved({"seven_day": {"utilization": 0.95, "resets_at": NOW + 5 * 86400}}, NOW)
	assert_eq(high.state, QuotaMonitor.QuotaState.UNKNOWN, "vieja al 95 %: tampoco pausa")
	high.observe_update(_update(0.1, 0.2))
	assert_false(high.is_stale(), "el dato del agente la reemplaza")
	assert_eq(high.utilization("seven_day"), 0.2, "con lo que informó")
	assert_eq(high.state, QuotaMonitor.QuotaState.NORMAL, "y vuelve a contar")

	var live := _monitor()
	live.observe_update(_update(0.3, 0.3))
	live.restore_saved({"seven_day": {"utilization": 0.9, "resets_at": 0}}, NOW)
	assert_eq(live.utilization("seven_day"), 0.3, "con datos de esta sesión no se restaura nada")
	_clock[0] = NOW
	DirAccess.remove_absolute(ProjectSettings.globalize_path(book.path))


## `claude -p /usage` (Claude Code 2.1.346): la cuota antes del primer mensaje, sin tokens.
func test_claude_usage_text() -> void:
	var offset := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local := func(month: int, day: int, hour: int, minute: int, year: int = 2026) -> int:
		return Time.get_unix_time_from_datetime_dict({"year": year, "month": month, "day": day, "hour": hour, "minute": minute, "second": 0}) - offset
	var text := "You are currently using your subscription to power your Claude Code usage\n\nCurrent session: 42% used · 59m of 5h · resets Oct 21, 7:10pm (America/Argentina/Buenos_Aires)\nCurrent week (all models): 30% used · day 3 of 7 · resets Jan 2, 2am (America/Argentina/Buenos_Aires)\nCurrent week (Fable): 12.5% used · resets Oct 24, 12am (UTC)\n\nLast 24h · 607 requests · 10 sessions\n  62%  Start fresh when you switch tasks"
	var windows := QuotaMonitor.parse_claude_usage(text, NOW)
	assert_eq(windows.keys(), [QuotaMonitor.WINDOW_CURRENT, QuotaMonitor.WINDOW_WEEKLY, "seven_day_overage_included"], "las tres semanas: %s" % [windows])
	assert_true(absf(windows.five_hour.utilization - 0.42) < 0.001, "sesión 42 %")
	assert_eq(windows.five_hour.resets_at, local.call(10, 21, 19, 10), "7:10pm en la zona del sistema")
	assert_eq(windows.seven_day.resets_at, local.call(1, 2, 2, 0, 2027), "enero visto en octubre: el año que viene")
	assert_eq(windows.seven_day_overage_included.resets_at, local.call(10, 24, 0, 0), "12am es medianoche")
	assert_true(absf(windows.seven_day_overage_included.utilization - 0.125) < 0.001, "con decimales")
	assert_eq(QuotaMonitor.parse_claude_usage("Estimated cost: $0.0000\nUsage: 0 input, 0 output", NOW), {}, "con API key no hay ventanas")
	var monitor := _monitor()
	monitor.observe_windows(QuotaMonitor.parse_claude_usage(text, NOW), text)
	assert_true(monitor.has_data() and not monitor.is_stale(), "cuenta como datos frescos")
