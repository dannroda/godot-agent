@tool
extends RefCounted
## Un aviso por ventana de cuota (5 h, semana, semana del modelo en uso) al pasar el umbral de aviso,
## una vez por ciclo de la ventana. La cuota guardada de antes (stale) no avisa: puede ser vieja.

const QuotaMonitor := preload("../../core/quota_monitor.gd")
const AgentTheme := preload("../agent_theme.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")

## Dos reinicios a menos de esto son el mismo ciclo: el /usage del CLI lo da al minuto y los turnos, al segundo.
const CYCLE_SLACK_S := 3600

## Ventanas ya avisadas en esta pestaña: {ventana: resets_at}.
var _warned: Dictionary = {}
## Toasts ya mostrados ("ventana@hora de reinicio"): las pestañas de la misma cuenta no los repiten.
static var _toasted: Dictionary = {}


## Los avisos nuevos: [{text, toast}]. `toast` es falso si otra pestaña ya lo mostró.
func check(quota: QuotaMonitor) -> Array[Dictionary]:
	var notices: Array[Dictionary] = []
	if quota.is_stale() or quota.is_limited():
		return notices
	for window: String in [QuotaMonitor.WINDOW_CURRENT, QuotaMonitor.WINDOW_WEEKLY] + Array(quota.model_windows()):
		var cycle := quota.resets_at(window)
		if not quota.applies(window) or quota.utilization(window) < quota.warn_threshold or absi(int(_warned.get(window, -CYCLE_SLACK_S * 2)) - cycle) < CYCLE_SLACK_S:
			continue
		_warned[window] = cycle
		# Por hora de reinicio redondeada: otra pestaña de la misma cuenta lo ve igual aunque la precisión difiera.
		var key := "%s@%d" % [window, roundi(cycle / float(CYCLE_SLACK_S))]
		notices.append({"text": I18n.t("Plan quota: %s") % quota.describe_window(window), "toast": not _toasted.has(key)})
		_toasted[key] = true
	return notices


static func toast(text: String) -> void:
	if Engine.is_editor_hint() and AgentTheme.editor():
		AgentTheme.editor().get_editor_toaster().push_toast(text, 1)  # SEVERITY_WARNING: EditorToaster no existe en la app
