extends "test_case.gd"
## La hora de cada mensaje: se guarda en el historial y al reabrir la sesión sale la original.

const SessionHistory := preload("res://addons/forge_agent/session/session_history.gd")
const SessionModel := preload("res://addons/forge_agent/session/session_model.gd")
const EntryView := preload("res://addons/forge_agent/ui/dock/entries/entry_view.gd")


func test_clock_text() -> void:
	var now := 1_765_800_000.0  # 2025-12-15 12:00 UTC
	assert_eq(EntryView.clock_text(now - 3600.0, now, 0), "11:00")
	assert_eq(EntryView.clock_text(now - 86400.0 * 2, now, 0), "13/12 12:00")
	assert_eq(EntryView.clock_text(now, now, -3 * 3600), "09:00")
	assert_eq(EntryView.clock_text(0.0, now, 0), "")


func test_replay_keeps_the_original_time() -> void:
	var model := SessionModel.new()
	SessionHistory.replay({"events": [
		{"type": "user", "text": "hola", "at": 1000},
		{"type": "update", "update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "buenas"}}, "at": 1060},
		{"type": "user", "text": "sin hora"},
	]}, model)
	var entries := model.entries()
	assert_eq(entries.size(), 3)
	assert_eq(entries[0].created_unix, 1000.0)
	assert_eq(entries[1].created_unix, 1060.0)
	assert_eq(entries[2].created_unix, 0.0, "un historial viejo no inventa la hora")
	assert_true(model.add_user_message("nuevo").created_unix > 0.0)
