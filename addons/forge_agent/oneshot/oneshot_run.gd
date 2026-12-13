@tool
extends Node
## Loop del One-shot (spec §10 y §10.1):
## - prompt inicial con el objetivo, el plan, los checks y la verificación con run_scene;
## - checkpoint git antes de cada tarea del plan (cuando una entrada pasa a in_progress);
## - presupuestos de tiempo, tokens y playtests: aviso al 80 %, cierre con reporte al 100 %;
## - lo que el usuario escribe en el chat (guide) se encola para el fin del turno;
## - cuota del plan: pausa al terminar la tarea o el turno (con un tope de espera), "limitado" con cpN-quota y reanudación;
## - el estado se guarda en disco mientras corre (D37): si el editor se cierra o se cae, al volver
##   el run queda en pausa y «Retomar» reabre la sesión del agente;
## - cuando el agente da el objetivo por cumplido, un evaluador aparte (sesión nueva, sin el
##   contexto del que construye y sin permisos de edición) juega el juego y decide los checks; si no
##   pasa, sus hallazgos vuelven como el próximo turno (D55).
## La UI (pantalla One-shot) solo lee el estado y llama a los métodos públicos.

signal changed
signal activity_added(entry: Dictionary)
## Se cargó un run guardado (la UI rearma la actividad).
signal restored
## El informe del run terminado está listo (`last_report`).
signal report_ready
## El run pasó a otra sesión (bind): la pantalla vuelve a conectarse a su modelo y su cuota.
signal controller_changed

const SessionController := preload("../session/session_controller.gd")
const SessionModel := preload("../session/session_model.gd")
const ProjectModes := preload("../core/project_modes.gd")
const ChatEntry := preload("../session/chat_entry.gd")
const ToolCall := preload("../session/tool_call.gd")
const QuotaMonitor := preload("../core/quota_monitor.gd")
const GitCheckpoints := preload("git_checkpoints.gd")
const FindingsParser := preload("../review/findings_parser.gd")
const ReviewStore := preload("../review/review_store.gd")
const PlaytestMemory := preload("res://addons/forge_anvil_common/review/playtest_memory.gd")
const OneShotStore := preload("oneshot_store.gd")
const LoopDetector := preload("loop_detector.gd")
const RunReport := preload("run_report.gd")
const GameCriteria := preload("game_criteria.gd")
const OneShotFiles := preload("oneshot_files.gd")
const PermissionPolicy := preload("../session/permission_policy.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")
const HarnessPrompts := preload("../session/harness_prompts.gd")
const AgentLog := preload("res://addons/forge_anvil_common/core/agent_log.gd")
const BoardTask := preload("board_task.gd")
const ModeModels := preload("../core/mode_models.gd")
const AgentProfile := preload("../core/agent_profile.gd")
const AgentAccounts := preload("../session/agents/agent_accounts.gd")
const AccountChoices := preload("../session/agents/account_choices.gd")

enum RunPhase { IDLE, PREPARING, RUNNING, PAUSED, PAUSED_QUOTA, LIMITED, WAITING_CONFIRM, CLOSING, FINISHED, SPEC_REVIEW, EVALUATING }

## Cambios de fase esperados (m13-12). Todo cambio pasa por _set_phase: uno que no está acá se
## anota en el Agent Log y se aplica igual (la tabla documenta y avisa, no bloquea).
## IDLE/FINISHED → PAUSED/PAUSED_QUOTA es la carga de un run guardado (_apply); → PAUSED desde
## cualquier fase activa incluye «Volver acá» (restore).
const RUN_PHASE_TRANSITIONS: Dictionary = {
	RunPhase.IDLE: [RunPhase.PREPARING, RunPhase.PAUSED, RunPhase.PAUSED_QUOTA],
	RunPhase.PREPARING: [RunPhase.RUNNING, RunPhase.FINISHED],
	RunPhase.RUNNING: [RunPhase.PAUSED, RunPhase.PAUSED_QUOTA, RunPhase.LIMITED, RunPhase.CLOSING, RunPhase.SPEC_REVIEW, RunPhase.EVALUATING, RunPhase.FINISHED],
	RunPhase.PAUSED: [RunPhase.RUNNING, RunPhase.FINISHED],
	RunPhase.PAUSED_QUOTA: [RunPhase.RUNNING, RunPhase.WAITING_CONFIRM, RunPhase.PAUSED, RunPhase.FINISHED],
	RunPhase.LIMITED: [RunPhase.RUNNING, RunPhase.WAITING_CONFIRM, RunPhase.PAUSED, RunPhase.FINISHED],
	RunPhase.WAITING_CONFIRM: [RunPhase.RUNNING, RunPhase.PAUSED, RunPhase.FINISHED],
	RunPhase.CLOSING: [RunPhase.FINISHED, RunPhase.RUNNING, RunPhase.PAUSED],
	RunPhase.FINISHED: [RunPhase.PREPARING, RunPhase.PAUSED, RunPhase.PAUSED_QUOTA],
	RunPhase.SPEC_REVIEW: [RunPhase.RUNNING, RunPhase.PAUSED, RunPhase.FINISHED],
	RunPhase.EVALUATING: [RunPhase.RUNNING, RunPhase.PAUSED, RunPhase.LIMITED, RunPhase.FINISHED],
}

## En qué parte del trabajo está el run, aparte de la fase (que dice si corre, espera o terminó).
## SPEC_APPROVAL: falta que el usuario apruebe el spec (el próximo fin de turno pasa a SPEC_REVIEW).
## BUILDING: el agente construye. EVALUATION: una vuelta de QA en curso o cortada; si la fase no es
## EVALUATING, «Retomar» la vuelve a empezar en la misma vuelta. Se guarda con el run.
enum RunStage { SPEC_APPROVAL, BUILDING, EVALUATION }

## Cómo se llama cada etapa para el usuario (tooltip del encabezado, m13-29).
const STAGE_LABELS: Dictionary = {
	RunStage.SPEC_APPROVAL: "spec approval",  # i18n
	RunStage.BUILDING: "building",  # i18n
	RunStage.EVALUATION: "evaluation",  # i18n
}

## Cambios de etapa esperados (por _set_stage, como las fases). Un run nuevo o cargado de disco
## arranca de cero y no se compara con la etapa del anterior.
const RUN_STAGE_TRANSITIONS: Dictionary = {
	RunStage.SPEC_APPROVAL: [RunStage.BUILDING],
	RunStage.BUILDING: [RunStage.EVALUATION],
	RunStage.EVALUATION: [RunStage.BUILDING],
}

const PHASE_LABELS: Dictionary = {
	RunPhase.IDLE: "Not started",  # i18n
	RunPhase.PREPARING: "Preparing",  # i18n
	RunPhase.RUNNING: "Running",  # i18n
	RunPhase.PAUSED: "Paused",  # i18n
	RunPhase.PAUSED_QUOTA: "Paused for quota",  # i18n
	RunPhase.LIMITED: "Limited",  # i18n
	RunPhase.WAITING_CONFIRM: "Ready to resume",  # i18n
	RunPhase.CLOSING: "Closing",  # i18n
	RunPhase.FINISHED: "Finished",  # i18n
	RunPhase.SPEC_REVIEW: "Spec to review",  # i18n
	RunPhase.EVALUATING: "Evaluating",  # i18n
}
const BUDGET_TIME := "time"
const BUDGET_TOKENS := "tokens"
const BUDGET_PLAYTESTS := "playtests"
const BUDGET_LABELS: Dictionary = {
	BUDGET_TIME: "Time",  # i18n
	BUDGET_TOKENS: "Tokens",  # i18n
	BUDGET_PLAYTESTS: "Playtests",  # i18n
}
const WARN_RATIO := 0.8
## Motivo de cierre por presupuesto: en inglés con el id del presupuesto para el agente; traducido
## con la etiqueta para la UI (_close_reason_text).
const BUDGET_CLOSE_REASON := "The %s budget ran out."  # i18n
## Turnos seguidos que terminan sin avance en el plan antes de dar el One-shot por terminado.
const MAX_IDLE_CONTINUES := 3
const ACTIVITY_LINE_CHARS := 140
const ACTIVITY_LIMIT := 400
## Sin hora de reinicio en una pausa por cuota, se reintenta cada tanto.
const PAUSE_RETRY_S := 3600
## Con la pausa por cuota programada, el run espera a que termine la tarea o el turno. Si eso no
## pasa en este tiempo, o la cuota llega a QUOTA_PAUSE_HARD, corta el turno y pausa igual.
const QUOTA_PAUSE_GRACE_S := 600
const QUOTA_PAUSE_HARD := 0.98
## Fases sin trabajo y cómo cuentan en los tiempos del informe.
const WAIT_KINDS: Dictionary = {
	RunPhase.PAUSED_QUOTA: "quota", RunPhase.LIMITED: "quota", RunPhase.WAITING_CONFIRM: "quota",
	RunPhase.PAUSED: "paused", RunPhase.SPEC_REVIEW: "spec_review",
}
## Cómo terminó el turno, para la actividad (end_turn = normal, sin nota).
const TURN_END_NOTES: Dictionary = {
	"cancelled": "cut short",  # i18n
	"error": "with an error",  # i18n
	"max_tokens": "out of output tokens",  # i18n
	"refusal": "the agent refused",  # i18n
}
## Sesión reabierta (por qué, en _reopen_reason) para la actividad: con session/load o una nueva.
const REOPEN_LOADED: Dictionary = {
	"editor": "The editor had closed: reopened the session with session/load",  # i18n
	"lost": "The session was lost: reopened the session with session/load",  # i18n
	"account": "Account switch: reopened the session with session/load",  # i18n
	"profile": "Agent switch: reopened the session with session/load",  # i18n
}
const REOPEN_NEW: Dictionary = {
	"editor": "The editor had closed: opened a new session with the plan summary",  # i18n
	"lost": "The session was lost: opened a new session with the plan summary",  # i18n
	"account": "Account switch: opened a new session with the plan summary",  # i18n
	"profile": "Agent switch: opened a new session with the plan summary",  # i18n
}
const TICK_S := 0.5
## Vueltas de QA por defecto (D55): evaluaciones como mucho, con una vuelta de corrección entre
## una y otra. 0 apaga el evaluador.
## Las etapas con agente propio (m6-20).
const STAGE_SPEC := "spec"
const STAGE_QA := "qa"
const QA_ROUNDS := 2
## Encabezado del prompt del evaluador (el agente falso de los tests lo reconoce por esto).
const QA_MARKER := "QA evaluation (One-shot)"
const QA_MODE_RULES := "You are the QA evaluator of a game another agent built: play it and read it, but do not change anything. Editing files, scenes or project settings and running shell commands are denied."
## Permisos del evaluador: lee, diagnostica y corre el juego; no edita.
const QA_RESTRICTIONS: Dictionary = {
	PermissionPolicy.GROUP_READ: PermissionPolicy.ALLOW,
	PermissionPolicy.GROUP_DIAGNOSTICS: PermissionPolicy.ALLOW,
	PermissionPolicy.GROUP_RUN: PermissionPolicy.ALLOW,
	PermissionPolicy.GROUP_EDIT_SCENE: PermissionPolicy.DENY,
	PermissionPolicy.GROUP_EDIT_FILES: PermissionPolicy.DENY,
	PermissionPolicy.GROUP_PROJECT: PermissionPolicy.DENY,
	PermissionPolicy.GROUP_ADDONS: PermissionPolicy.DENY,
	PermissionPolicy.GROUP_SHELL: PermissionPolicy.DENY,
}
## Hallazgos que van a la actividad por vuelta (el resto está en qa-<n>.md).
const QA_ACTIVITY_FINDINGS := 6
## Cada cuánto se guarda el run como mucho (además de en cada cambio de fase).
const SAVE_INTERVAL_MS := 2000

var controller: SessionController
var model: SessionModel
var quota: QuotaMonitor
var git: GitCheckpoints
## (rutas relativas al proyecto) -> void: recarga del editor después de "Volver acá".
var after_restore: Callable
## (id de la sesión perdida, o "") -> bool (await): reabre esa sesión con session/load si se puede;
## si no, abre una nueva.
var restart_session: Callable
## () -> void (await): antes de empezar un run, o de retomar uno que vino de disco, el plugin le da
## su propia pestaña de sesión con bind() (m17-19). Sin esto, el run usa el controller de setup().
var prepare_session: Callable
## La cuenta o el perfil elegido en «Cambiar de cuenta» (m6-22), para el próximo relanzamiento:
## el plugin la toma con take_switch_profile(). null = el agente con el que corría.
var switch_profile: AgentProfile
## Callable() -> Array[Dictionary]: las cuentas y perfiles a los que pasar (AccountChoices.list),
## para «Cambiar de cuenta» y la cadena de reserva (m6-21).
var account_choices: Callable
var _new_session_on_resume: bool = false
## Retomar solo al reiniciarse la cuota (Settings) o esperar confirmación.
var resume_auto: bool = true
## Cadena de reserva (m6-21): al agotarse la cuota, sigue con la siguiente cuenta del mismo agente
## (account_choices) en vez de pausar. Pausa solo cuando no queda ninguna.
var reserve_accounts: bool = false
var _reserve_pending: bool = false
## Dónde se guardan los runs (sin carpeta, no se guardan).
var store := OneShotStore.new()
## Loops del agente (D38); `repeats` sale de la config del proyecto.
var loops := LoopDetector.new()
## Métricas para el informe final (D39).
var report := RunReport.new()
## Criterios de evaluación del juego (D40), con los pesos y umbrales del proyecto.
var criteria: Array[Dictionary] = GameCriteria.resolve()
## spec.md, progress.md y qa-<n>.md en el proyecto (D41).
var files := OneShotFiles.new()
## El agente escribe el spec y espera «Aprobar spec» antes de construir.
var spec_review: bool = false
## El modo del proyecto del constructor (m11-39), como se leyó al empezar, o {}. Se aplica al build y
## al arreglo; el evaluador y el QA siguen como siempre. Lo que el modo haría preguntar se niega.
var builder_mode: Dictionary = {}
## El agente elegido en el formulario (m6-19): {"profile": id, "account": carpeta o ""}. Con {} la
## pestaña del run copia el de la pestaña desde la que se lanzó (m17-19). Se guarda con el run, así
## uno retomado de disco vuelve con el mismo agente y la misma cuenta.
var agent: Dictionary = {}
## Agentes por etapa (m6-20), opt-in desde el formulario: {"spec": choice, "qa": choice}, cada uno
## {profile, account, model: {value, name}}. Una etapa sin entrada, o igual al constructor, usa la
## sesión de siempre. Otro perfil o cuenta relanza el proceso de la pestaña con ese agente: el QA
## abre una sesión nueva y vuelve al constructor con session/load (la suya, con su perfil); el spec
## lo escribe el otro agente y el constructor arranca una sesión nueva que lee el spec.
var stage_agents: Dictionary = {}
## (choice: Dictionary, lost_id: String) -> bool (await): relanza la sesión del run con el agente de
## `choice` ({profile, account}; {} = el de la pestaña) y retoma `lost_id` si puede. Lo pone el plugin.
var open_with_agent: Callable
## La vuelta de QA en curso corre con otro agente: volver al constructor relanza con el suyo.
var _qa_other_agent: bool = false
## El constructor todavía no recibió su primer prompt después del spec de otro agente (se pausó o se
## cayó mientras abría su sesión): Reanudar se lo manda. -1 = no; 0/1 = pendiente, sin/con cambios.
var _builder_pending: int = -1
## La última elección con que se abrió la sesión (m6-20): si la próxima es otra cuenta, la cuota medida
## no es la suya.
var _open_choice: Dictionary = {}
## Informe del último run terminado, o {} mientras corre.
var last_report: Dictionary = {}
## Vueltas de QA (D55); 0 = sin evaluador: valen los checks que reporta el agente.
var qa_max_rounds: int = QA_ROUNDS
## Vuelta de QA en curso o la última (0 = todavía no se evaluó).
var qa_round: int = 0
## Resultado de cada vuelta: {round, passed, weighted, failing_checks, failing_criteria, findings, file}.
var qa_results: Array[Dictionary] = []

## Solo cambia por _set_phase.
var phase: RunPhase = RunPhase.IDLE
## Cambios de fase o de etapa que no estaban en las tablas (diagnóstico): cuántos y el último.
var unexpected_transitions: int = 0
var last_unexpected_transition: String = ""
var goal: String = ""
## Archivos de referencia del usuario (un GDD, arte de referencia…), con la ruta que lee el agente.
var references: PackedStringArray = []
## La tarea o el hito del tablero de Scope Compass del run (m7-56), o "": se pone antes de start().
var board_item: String = ""
## "task" o "milestone".
var board_kind: String = "task"
## {time: minutos, tokens, playtests}; 0 = sin límite.
var budgets: Dictionary = {BUDGET_TIME: 45, BUDGET_TOKENS: 1500000, BUDGET_PLAYTESTS: 8}
var used: Dictionary = {BUDGET_TIME: 0.0, BUDGET_TOKENS: 0, BUDGET_PLAYTESTS: 0}
var checkpoints_enabled: bool = false
var checks: Array[Dictionary] = []
var activity: Array[Dictionary] = []
var last_capture: Image
var last_capture_caption: String = ""
var finish_reason: String = ""
## Por qué se pausó solo (un loop): se muestra en la pantalla hasta que se retoma.
var pause_note: String = ""
## Tarea en la que hay que retomar (pausa, límite o "Volver acá").
var resume_task: String = ""
## Fin de la pausa por cuota (unix; 0 = sin hora).
var quota_resume_at: int = 0
var quota_pause_grace_s: int = QUOTA_PAUSE_GRACE_S
## Cuándo se programó la pausa por cuota (0 = no hay); para el tope de QUOTA_PAUSE_GRACE_S.
var _quota_scheduled_msec: int = 0
var run_id: String = ""
## El run se cargó de disco después de un cierre o una caída del editor.
var recovered: bool = false

var _started_msec: int = 0
enum TurnExecState { IDLE, RUNNING, CANCELLING_TO_CONTINUE }
const TURN_EXEC_STATE_TRANSITIONS: Dictionary = {
	TurnExecState.IDLE: [TurnExecState.RUNNING],
	TurnExecState.RUNNING: [TurnExecState.IDLE, TurnExecState.CANCELLING_TO_CONTINUE],
	TurnExecState.CANCELLING_TO_CONTINUE: [TurnExecState.IDLE],
}
## Hay un turno del run en vuelo (de _run_turn o _run_qa_turn). No sale del estado de la sesión
## (PROMPTING): send_prompt espera la cuota, el snapshot y el modo antes de pasar a PROMPTING.
var _turn_exec: TurnExecState = TurnExecState.IDLE
var _guidance: Array[String] = []
## Los textos de _guidance que escribió el usuario (los demás los pone el harness, p. ej. el aviso
## de loop): al salir quedan en la actividad como «enviado».
var _user_guidance: Array[String] = []
## Adjuntos de cada texto de _guidance (imágenes pegadas en el chat, m17-18), en el mismo orden.
## Solo en memoria: no se guardan con el run (un run recuperado los pierde).
var _guidance_blocks: Array[Array] = []
var _warned: Dictionary = {}
var _current_task: int = -1
var _plan_progress: int = 0
var _idle_continues: int = 0
var _counted_playtests: Dictionary = {}
var _captured_calls: Dictionary = {}
var _loop_calls: Dictionary = {}
## Ya se avisó de un loop en este turno: el detector del server MCP (m11-79) y el de las tool calls
## pueden ver el mismo, y el turno ya se corta con el primero.
var _loop_flagged_in_turn: bool = false
var _git_queue: Array[Callable] = []
var _git_busy: bool = false
## Operaciones git en curso o en cola: entre una y la siguiente hay un frame sin _git_busy.
var _git_pending: int = 0
var _close_reason: String = ""
## Ya se creó el cpN-quota de este límite (los reintentos fallidos no crean otro).
var _quota_checkpoint_done: bool = false
var _timer: Timer
## Último plan visto: lo que se guarda, y lo que se muestra mientras la sesión no se reabre.
var _plan_snapshot: Array = []
## Sesión del agente de un run cargado de disco: «Retomar» la reabre con session/load.
var _recovered_session_id: String = ""
## Por qué se reabre la sesión en el próximo resume() (para la actividad): "account" (cambio de
## cuenta) o "" (el editor se cerró o la sesión se perdió).
var _reopen_reason: String = ""
## Tool calls terminadas en el turno en curso, y desde cuándo está el run en su fase (para medir
## las esperas del informe, m6-16).
var _turn_tools: int = 0
var _phase_since_ms: int = 0
var _dirty: bool = false
var _capture_dirty: bool = false
var _last_save_msec: int = 0
## El editor se está cerrando: el run quedó guardado tal como estaba y no se vuelve a escribir.
var _suspended: bool = false
## Etapa del trabajo (spec, construcción o QA); solo cambia por _set_stage.
var _stage: RunStage = RunStage.BUILDING
## Sesión del agente que construye mientras evalúa el evaluador: se vuelve a ella después.
var _generator_session_id: String = ""
## Por qué terminaba el agente cuando se pidió la evaluación (si el evaluador no llega a decidir).
var _done_reason: String = ""

func setup(session_controller: SessionController, project_root: String) -> void:
	controller = session_controller
	model = controller.model
	quota = controller.quota
	git = GitCheckpoints.new(project_root)
	files.project_root = project_root

func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = TICK_S
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_connect_model(true)
	changed.connect(func() -> void: _dirty = true)

## Pasa el run a otra sesión (la pestaña del run, m17-19). Con un turno en curso no se cambia.
func bind(session_controller: SessionController) -> void:
	if session_controller == null or session_controller == controller or _turn_exec != TurnExecState.IDLE:
		return
	if is_inside_tree():
		_connect_model(false)
	controller = session_controller
	model = controller.model
	quota = controller.quota
	if is_inside_tree():
		_connect_model(true)
	controller_changed.emit()
	changed.emit()

func _connect_model(on: bool) -> void:
	var pairs := [[model.plan_changed, _on_plan_changed], [model.tool_call_changed, _on_tool_call_changed], [model.permission_requested, _on_permission_requested], [model.project_mode_denied, _on_project_mode_denied]]
	for pair: Array in pairs:
		var sig: Signal = pair[0]
		if on and not sig.is_connected(pair[1]):
			sig.connect(pair[1])
		elif not on and sig.is_connected(pair[1]):
			sig.disconnect(pair[1])

func is_active() -> bool:
	return not phase in [RunPhase.IDLE, RunPhase.FINISHED]

## Hay una operación git en curso (un checkpoint se crea en segundo plano).
func is_git_busy() -> bool:
	return _git_pending > 0

func phase_label() -> String:
	if phase == RunPhase.EVALUATING:
		return I18n.t("Evaluating · QA round %d") % qa_round
	return I18n.t(PHASE_LABELS[phase])

## Segundos desde el último cambio de fase (0 si el run se cargó de disco y todavía no cambió).
## Segundos en la fase actual; -1 si no se sabe (un run cargado de disco antes de su primer cambio de fase).
func phase_age_seconds() -> int:
	return (Time.get_ticks_msec() - _phase_since_ms) / 1000 if _phase_since_ms > 0 else -1

## La fase y la etapa para el agente, como describe_run_state(): «one-shot: evaluating, evaluation (40 s)».
func describe_phase() -> String:
	var text := "one-shot: %s, %s" % [RunPhase.keys()[phase].to_lower().replace("_", " "), STAGE_LABELS[_stage]]
	var age := phase_age_seconds()
	return text if age < 0 else "%s (%d s)" % [text, age]

## Fase "n de m" según el plan, o "".
func plan_position() -> String:
	var plan := current_plan()
	if plan.is_empty():
		return ""
	var index := _current_task if _current_task >= 0 else _completed_count()
	return I18n.t("task %d of %d") % [mini(index + 1, plan.size()), plan.size()]

## El plan del agente. Mientras un run cargado de disco no reabre su sesión (o si la sesión nueva
## todavía no mandó plan), el último que se vio.
func current_plan() -> Array:
	return _plan_snapshot if not _recovered_session_id.is_empty() or model.plan.is_empty() else model.plan

func budget_ratio(budget: String) -> float:
	var limit := float(budgets.get(budget, 0))
	if limit <= 0.0:
		return 0.0
	var value := float(used[budget]) / 60.0 if budget == BUDGET_TIME else float(used[budget])
	return value / limit

# --- inicio --------------------------------------------------------------------------------------

## Valida git: {ok, needs_wip_confirm, warning}. La UI pide confirmación del WIP y llama a start().
func preflight(use_checkpoints: bool) -> Dictionary:
	if not use_checkpoints:
		return {"ok": true, "needs_wip_confirm": false, "warning": ""}
	if not await git.check_available():
		return {"ok": true, "needs_wip_confirm": false, "warning": git.last_error}
	return {"ok": true, "needs_wip_confirm": not await git.is_clean(), "warning": ""}

## `reference_paths`: archivos que el usuario le dio (rutas del sistema o res://).
func start(goal_text: String, budget_values: Dictionary, use_checkpoints: bool, review_spec: bool = false, reference_paths: PackedStringArray = []) -> bool:
	if is_active():
		return false
	goal = goal_text.strip_edges()
	if prepare_session.is_valid():
		await prepare_session.call()
	references = PackedStringArray()
	run_id = OneShotStore.new_id()
	files.run_id = run_id
	spec_review = review_spec
	_set_stage(RunStage.SPEC_APPROVAL if review_spec or separate_spec() else RunStage.BUILDING, true)
	_qa_other_agent = false
	_builder_pending = -1
	_open_choice = agent
	recovered = false
	_recovered_session_id = ""
	_suspended = false
	_plan_snapshot = []
	budgets.merge(budget_values, true)
	used = {BUDGET_TIME: 0.0, BUDGET_TOKENS: 0, BUDGET_PLAYTESTS: 0}
	checks.clear()
	activity.clear()
	_guidance.clear()
	_guidance_blocks.clear()
	_user_guidance.clear()
	_warned.clear()
	_counted_playtests.clear()
	_captured_calls.clear()
	_loop_calls.clear()
	loops.reset()
	report.reset()
	last_report = {}
	pause_note = ""
	_current_task = -1
	_idle_continues = 0
	_close_reason = ""
	_set_turn_exec(TurnExecState.IDLE)
	_quota_checkpoint_done = false
	qa_round = 0
	qa_results.clear()
	_generator_session_id = ""
	_done_reason = ""
	finish_reason = ""
	resume_task = ""
	last_capture = null
	_started_msec = Time.get_ticks_msec()
	_set_phase(RunPhase.PREPARING)
	# Una tool de un MCP server de terceros en "ask" frena el run hasta que alguien conteste (m7-35).
	var asking := controller.mcp_servers_not_allowed(SessionModel.HarnessMode.ONESHOT)
	if not asking.is_empty():
		_add_activity("warning", I18n.t("These MCP servers ask for permission in One-shot: %s. The run waits at each of their tools; allow them in Settings → Permissions so it doesn't stop.") % ", ".join(asking))
	checkpoints_enabled = false
	if use_checkpoints:
		if await git.check_available():
			checkpoints_enabled = await git.start()
			if checkpoints_enabled:
				_add_activity("checkpoint", I18n.t("Branch %s · %s %s") % [git.agent_branch, git.checkpoints[0].name, git.checkpoints[0].label])
			else:
				_add_activity("warning", git.last_error)
		else:
			_add_activity("warning", git.last_error)
	# Después de git.start: los archivos nacen en la rama del agente.
	if not files.prepare():
		_add_activity("warning", I18n.t("Couldn't create %s: the agent won't have anywhere to write the spec") % files.relative_dir())
	if not reference_paths.is_empty():
		var added := files.add_references(reference_paths)
		references = added.paths
		if not (added.skipped as PackedStringArray).is_empty():
			_add_activity("warning", I18n.t("Couldn't use these reference files: %s") % ", ".join(added.skipped))
	var spec_agent := stage_agent(STAGE_SPEC)
	if not spec_agent.is_empty():  # el spec lo escribe otro agente (m6-20)
		if not await _open_with(spec_agent, ""):
			_finish(I18n.t("Couldn't open a session with the spec's agent."))
			return false
		_add_activity("session", I18n.t("The spec is written by %s") % _choice_label(spec_agent))
	elif not controller.is_connected_to_agent() and not await _restart_session(""):
		_finish(I18n.t("Couldn't open a session with the agent."))
		return false
	if reserve_accounts and controller.profile():  # qué cuenta toma cada tramo (m6-21)
		_add_activity("session", I18n.t("Account: %s") % _account_name(controller.profile()))
	# Remote Control (m7-21): los turnos que se mandan desde el celular no pasan por el run y
	# romperían los presupuestos y el conteo de checks. Se apaga antes de empezar.
	if not model.remote_control_url.is_empty():
		_add_activity("warning", I18n.t("Remote Control turned off: One-shot runs on its own."))
		await controller.send_prompt(_harness(controller.remote_control_command(false), HarnessPrompts.ONESHOT_REMOTE_OFF))
	model.set_harness_mode(SessionModel.HarnessMode.ONESHOT)
	_apply_builder_mode()
	if not spec_agent.is_empty():
		await _apply_stage_model(spec_agent)
	_set_phase(RunPhase.RUNNING)
	_timer.start()
	_run_turn(_harness(initial_prompt(), HarnessPrompts.ONESHOT_START))
	return true

func initial_prompt() -> String:
	var spec_step := "0. Before anything else, " + _spec_task()
	if spec_review:
		spec_step += " Then end the turn without building anything: the user reviews and approves it."
	elif separate_spec():
		spec_step += " Then end the turn without building anything: another agent makes the plan from it and builds the game."
	var lines: PackedStringArray = ["Goal (One-shot mode): %s" % goal]
	lines.append_array(BoardTask.spec_lines(board_item, board_kind) if separate_spec() else BoardTask.prompt_lines(board_item, board_kind, files.spec_path()))
	if not references.is_empty():
		lines.append_array(["", "Reference material from the user: read all of it before writing the spec. The spec and the game follow it; where it disagrees with the goal above, the goal wins."])
		lines.append_array(_reference_lines())
	if separate_spec():  # el agente del spec solo escribe el spec (m6-20)
		return "\n".join(lines + PackedStringArray(["", "Your part is only the spec:", spec_step]))
	return "\n".join(lines + PackedStringArray([
		"",
		"Work autonomously until the goal is met:",
		spec_step,
	]) + _build_steps())

func _spec_task() -> String:
	return "write the game spec in %s: mechanics, game loop (start → play → win or lose → restart), visual direction and what \"done\" means. Ambitious in scope but high level: no technical detail (no nodes, scripts or APIs)." % files.spec_path()

## Retomar al agente del spec (m6-20): sigue con el spec y no construye.
func _spec_resume_prompt() -> String:
	var after := "the user reviews and approves it" if spec_review else "another agent makes the plan from it and builds the game"
	return "Continue with the game spec in %s from where you left off. Your part is only the spec: when it's done, end the turn without building anything: %s." % [files.spec_path(), after]

## El primer prompt del constructor cuando el spec lo escribió otro agente (m6-20): sesión nueva, sin
## el contexto del que lo escribió.
func builder_prompt(edited: bool = false) -> String:
	var lines: PackedStringArray = ["Goal (One-shot mode): %s" % goal]
	lines.append_array(BoardTask.prompt_lines(board_item, board_kind, files.spec_path()))
	if not references.is_empty():
		lines.append_array(["", "Reference material from the user: read it before making the plan; where it disagrees with the goal above, the goal wins."])
		lines.append_array(_reference_lines())
	if files.has_spec():
		lines.append_array(["", "Another agent wrote the game spec in %s and it is approved%s: read it first, the game follows it." % [files.spec_path(), " with the user's changes" if edited else ""], "", "Work autonomously until the goal is met:"])
	else:  # el del spec no lo escribió: lo escribe el constructor
		lines.append_array(["", "Work autonomously until the goal is met:", "0. Before anything else, " + _spec_task()])
	return "\n".join(lines + _build_steps())

## Los pasos del constructor, del plan en adelante.
func _build_steps() -> PackedStringArray:
	var limits: PackedStringArray = []
	if int(budgets[BUDGET_TIME]) > 0:
		limits.append("%d min" % budgets[BUDGET_TIME])
	if int(budgets[BUDGET_TOKENS]) > 0:
		limits.append("%d tokens" % budgets[BUDGET_TOKENS])
	if int(budgets[BUDGET_PLAYTESTS]) > 0:
		limits.append("%d playtests" % budgets[BUDGET_PLAYTESTS])
	return PackedStringArray([
		"1. Make a plan from the spec with your plan or task tool (for example TodoWrite or TaskCreate/TaskUpdate), one entry per task. Mark each task in_progress when you start it and completed when you finish it: the harness sees the plan and creates a git checkpoint before each task.",
		"2. After each task, verify with godot.run_scene (with inputs if needed), godot.capture_game_frame and godot.get_errors.",
		"3. When you finish each task, update %s (what is done, what is missing, decisions and known problems: it is what whoever resumes will read) and report the current checks in a ```json {\"checks\":[{\"label\":\"…\",\"status\":\"pass|fail|pending\"}]} block." % files.progress_path(),
		"4. Budgets: %s. If you get close to a limit, prioritize leaving something playable." % (", ".join(limits) if not limits.is_empty() else "unlimited"),
		"Don't make commits or switch branches: the harness handles the git checkpoints.",
		"",
		GameCriteria.generator_text(criteria),
	])

func _reference_lines() -> PackedStringArray:
	var lines: PackedStringArray = []
	for path: String in references:
		lines.append("- %s" % path)
	return lines

# --- controles -----------------------------------------------------------------------------------

func pause() -> void:
	if phase != RunPhase.RUNNING and phase != RunPhase.EVALUATING:
		return
	resume_task = _task_name(_current_task)
	_set_phase(RunPhase.PAUSED)
	_add_activity("status", I18n.t("Paused by the user"))
	if _turn_exec != TurnExecState.IDLE:
		controller.cancel()

## Fases desde las que se puede retomar (Retomar, Reintentar, Cambiar de cuenta).
func can_resume() -> bool:
	return phase in [RunPhase.PAUSED, RunPhase.PAUSED_QUOTA, RunPhase.LIMITED, RunPhase.WAITING_CONFIRM]


func resume() -> void:
	if not can_resume():
		return
	var was_limited := phase == RunPhase.LIMITED or quota.is_limited()
	pause_note = ""
	_set_phase(RunPhase.RUNNING)
	if was_limited:
		quota.note_retry()
	if _stage == RunStage.EVALUATION:  # la vuelta de QA se cortó: se vuelve a empezar
		_evaluate()
		return
	# Un run cargado de disco retoma su propia sesión, aunque el dock tenga otra abierta.
	var from_disk := not _recovered_session_id.is_empty()
	if from_disk and prepare_session.is_valid():
		await prepare_session.call()
	if _builder_pending >= 0:  # el constructor no recibió su primer prompt (m6-20)
		_recovered_session_id = ""
		_build_from_spec(_builder_pending == 1)
		return
	var spec_only := _stage == RunStage.SPEC_APPROVAL and separate_spec()
	var lost_id := _recovered_session_id if from_disk else model.session_id
	if _new_session_on_resume:  # otro agente (m6-22): no puede cargar la sesión de este
		lost_id = ""
	_new_session_on_resume = false
	if not controller.is_connected_to_agent() or (from_disk and model.session_id != lost_id):
		var spec_agent := stage_agent(STAGE_SPEC) if _stage == RunStage.SPEC_APPROVAL else {}
		var reopened: bool
		if not spec_agent.is_empty():
			reopened = await _open_with(spec_agent, lost_id)
		else:
			reopened = await _restart_session(lost_id)
		if not reopened:
			_recovered_session_id = ""
			_finish(I18n.t("Couldn't reopen the session with the agent."))
			return
		_recovered_session_id = ""
		model.set_harness_mode(SessionModel.HarnessMode.ONESHOT)
		_apply_builder_mode()
		if not spec_agent.is_empty():
			await _apply_stage_model(spec_agent)
		var why := _reopen_reason if not _reopen_reason.is_empty() else ("editor" if from_disk else "lost")
		_reopen_reason = ""
		if spec_only:  # el agente del spec sigue solo con el spec
			_add_activity("session", I18n.t(REOPEN_LOADED[why] if not lost_id.is_empty() and model.session_id == lost_id else REOPEN_NEW[why]))
			_run_turn(_harness(_spec_resume_prompt() if model.session_id == lost_id else initial_prompt(), HarnessPrompts.ONESHOT_RESUME))
			return
		if not lost_id.is_empty() and model.session_id == lost_id:
			_add_activity("session", I18n.t(REOPEN_LOADED[why]))
			_run_turn(_harness(_resume_prompt(), HarnessPrompts.ONESHOT_RESUME))
		else:
			_add_activity("session", I18n.t(REOPEN_NEW[why]))
			_run_turn(_harness(_summary_prompt(), HarnessPrompts.ONESHOT_SUMMARY))
		return
	_recovered_session_id = ""
	_run_turn(_harness(_spec_resume_prompt() if spec_only else _resume_prompt(), HarnessPrompts.ONESHOT_RESUME))


## Cambio de cuenta (m6-15): la cuota medida era de la cuenta anterior. Se relanza el proceso del
## agente, que lee las credenciales nuevas, y se retoma la misma sesión con session/load.
## `target` (m6-22): la cuenta o el perfil elegido en «Cambiar de cuenta». Otra cuenta del mismo
## agente retoma la misma sesión (copiada a la carpeta de esa cuenta); otro agente abre una sesión
## nueva con el resumen del plan, sin la conversación.
func switch_account(target: AgentProfile = null, reason: String = "") -> void:
	if not can_resume():
		return
	var session_id := _recovered_session_id if not _recovered_session_id.is_empty() else model.session_id
	var current := controller.profile()
	var other_agent := target != null and current != null and target.id != current.id
	if target and current and not other_agent:
		AccountChoices.carry_session(current, target, session_id)
	quota.forget_account()
	quota_resume_at = 0
	report.count("account_switches")
	if not reason.is_empty():
		_add_activity("quota", reason)
	elif other_agent:
		_add_activity("session", I18n.t("Switching to %s: a new session with the plan summary (the conversation is not carried over)") % target.display_name)
	elif target:
		_add_activity("session", I18n.t("Account switch to %s: restarting the agent and resuming the same session") % _account_name(target))
	else:
		_add_activity("session", I18n.t("Account switch: restarting the agent and resuming the same session"))
	switch_profile = target
	if target:
		# Con agentes por etapa (m6-20): cambia quien estaba corriendo. En el QA o el spec de otro
		# agente es la elección de esa etapa (la vuelta al constructor sigue con el suyo); si no, el
		# del constructor, que usan las vueltas al constructor y el spec aparte.
		var picked := {"profile": target.id, "account": target.account_dir}
		var stage_key := _running_stage_key()
		if stage_key.is_empty():
			agent = picked
		else:
			var choice: Dictionary = (stage_agents.get(stage_key, {}) as Dictionary).duplicate()
			choice.merge(picked, true)
			choice["label"] = target.label()
			stage_agents[stage_key] = choice
			switch_profile = null  # la etapa se abre con _open_with, no con el relanzamiento de siempre
		_open_choice = picked
	controller.stop()
	_recovered_session_id = "" if other_agent else session_id
	_new_session_on_resume = other_agent
	_reopen_reason = "profile" if other_agent else "account"
	resume()


## La etapa con agente propio que corre ahora ("" = el constructor): el QA de otro agente durante
## una vuelta de QA, o el spec aparte mientras se escribe.
func _running_stage_key() -> String:
	if _stage == RunStage.EVALUATION and _qa_other_agent:
		return STAGE_QA
	if _stage == RunStage.SPEC_APPROVAL and separate_spec():
		return STAGE_SPEC
	return ""


## Lo que el plugin usa al relanzar después de «Cambiar de cuenta» (una vez): null = el de siempre.
func take_switch_profile() -> AgentProfile:
	var profile := switch_profile
	switch_profile = null
	return profile


static func _account_name(profile: AgentProfile) -> String:
	var dir := AccountChoices.effective_dir(profile)
	return "%s (%s)" % [profile.display_name, AgentAccounts.name_of(dir)] if not dir.is_empty() else profile.display_name


func stop() -> void:
	if not is_active():
		return
	if _turn_exec != TurnExecState.IDLE:
		controller.cancel()
	_finish(I18n.t("Stopped by the user."))


## Con el run en curso, lo que se escribe en el dock lo guía (`guide`). true si lo tomó.
func take_dock_prompt(text: String, blocks: Array = []) -> bool:
	if not is_active():
		return false
	guide(text, blocks)
	return true


## Con el run en curso, «Reintentar» del dock retoma el run en su sesión en lugar de abrir una en
## blanco; si no se puede, lo avisa en `dock_model`. true si lo tomó.
func take_dock_retry(dock_model: SessionModel) -> bool:
	if not is_active():
		return false
	if can_resume():
		resume()
	else:
		dock_model.add_notice(I18n.t("The One-shot is still running: pause or stop it from the One-shot screen."), ChatEntry.NoticeLevel.INFO)
	return true


## Login hecho desde el dock o desde «Cambiar de cuenta»: si el run espera, retoma su sesión con la
## cuenta nueva (m6-15). true si lo tomó.
func take_login() -> bool:
	if not is_active() or not can_resume():
		return false
	switch_account()
	return true


## Lo que el usuario escribe en el chat del dock: se manda al terminar el turno actual (o ya, si no hay turno en curso).
## `blocks`: lo que adjuntó (imágenes, archivos), que viaja con el texto (m17-18).
func guide(text: String, blocks: Array = []) -> void:
	text = text.strip_edges()
	if (text.is_empty() and blocks.is_empty()) or not is_active():
		return
	report.count("guidance")
	if not _recovered_session_id.is_empty():  # primero se reabre la sesión del run
		_queue_guidance(text, blocks)
		resume()
		return
	# Evaluando, el que construye no tiene sesión abierta: la guía espera a la vuelta de corrección.
	if _turn_exec != TurnExecState.IDLE or phase in [RunPhase.PREPARING, RunPhase.CLOSING, RunPhase.LIMITED, RunPhase.EVALUATING]:
		_queue_guidance(text, blocks)
		changed.emit()
		return
	if phase in [RunPhase.PAUSED, RunPhase.PAUSED_QUOTA, RunPhase.WAITING_CONFIRM, RunPhase.SPEC_REVIEW]:
		pause_note = ""
		_set_phase(RunPhase.RUNNING)
	_add_activity("guide", I18n.t("sent: %s") % _guidance_label(text, blocks))
	_run_turn(_user_prompt(text), blocks)


## La guía espera al final del turno: queda en la actividad y en el chat, para que se vea que no
## se perdió (m6-14).
func _queue_guidance(text: String, blocks: Array = []) -> void:
	_push_guidance(text, blocks)
	_user_guidance.append(text)
	_add_activity("guide", I18n.t("queued: %s") % _guidance_label(text, blocks))
	model.add_notice(I18n.t("One-shot · queued: “%s”. The agent gets it when the current turn ends.") % _guidance_label(text, blocks).left(120), ChatEntry.NoticeLevel.INFO)


func _push_guidance(text: String, blocks: Array = []) -> void:
	_guidance.append(text)
	_guidance_blocks.append(blocks)


## Saca la próxima guía: `[prompt, blocks]`. La del usuario sale con _user_prompt (con el spec sin
## aprobar, el pedido va envuelto para que el agente no construya).
func _pop_guidance() -> Array:
	var text: String = _guidance.pop_front()
	var blocks: Array = _guidance_blocks.pop_front() if not _guidance_blocks.is_empty() else []
	var index := _user_guidance.find(text)
	if index < 0:
		return [text, blocks]
	_user_guidance.remove_at(index)
	_add_activity("guide", I18n.t("sent: %s") % _guidance_label(text, blocks))
	return [_user_prompt(text), blocks]


## Texto de la guía para la actividad y los avisos: con los adjuntos contados.
static func _guidance_label(text: String, blocks: Array) -> String:
	if blocks.is_empty():
		return text
	var count := I18n.t("1 attachment") if blocks.size() == 1 else I18n.t("%d attachments") % blocks.size()
	return ("%s · 📎 %s" % [text, count]) if not text.is_empty() else "📎 " + count


## El prompt de un mensaje del usuario. Con el spec sin aprobar, el pedido es un cambio al spec: el
## agente lo aplica y vuelve a esperar la aprobación en vez de ponerse a construir (m17-15).
func _user_prompt(text: String) -> String:
	if _stage != RunStage.SPEC_APPROVAL:
		return text
	var spec := files.relative_dir().path_join(OneShotFiles.SPEC)
	return _harness(("The user hasn't approved the spec yet and asks for this: %s\n\n" % text) + \
		("Apply it to %s (answer in the chat if it's a question) and end the turn without building anything: the user reviews the spec again and approves it." % spec),
		HarnessPrompts.ONESHOT_SPEC_CHANGE)


## Marca `text` como prompt del harness (m12-44): en el chat sale plegado con `label`, no como
## mensaje del usuario. Devuelve `text`.
func _harness(text: String, label: String) -> String:
	return controller.label_prompt(text, label) if controller else text


## Presupuestos nuevos con el run en curso (m6-12); 0 = sin límite. Los avisos del 80 % se rearman
## y, si el run iba a cerrar por presupuesto y ahora alcanza, sigue: si ya se pidió el reporte
## final, ese turno queda como uno más.
func set_budgets(values: Dictionary) -> void:
	if not is_active():
		return
	for budget: String in [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS]:
		if values.has(budget):
			budgets[budget] = maxi(int(values[budget]), 0)
		if budget_ratio(budget) < WARN_RATIO:
			_warned.erase(budget)
	report.count("budget_changes")
	_add_activity("budget", I18n.t("Budgets: %s") % budgets_text())
	var exhausted := [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS].any(func(budget: String) -> bool: return budget_ratio(budget) >= 1.0)
	if not _closed_budget().is_empty() and not exhausted:
		_close_reason = ""
		_add_activity("budget", I18n.t("With the new budget, the run continues"))
		if phase == RunPhase.CLOSING:
			_set_phase(RunPhase.RUNNING)
		elif phase == RunPhase.RUNNING:
			if _turn_exec != TurnExecState.IDLE:
				_set_turn_exec(TurnExecState.CANCELLING_TO_CONTINUE)
			else:
				_run_turn(_harness(_resume_prompt(), HarnessPrompts.ONESHOT_RESUME))
	_check_budgets()
	changed.emit()


func budgets_text() -> String:
	var parts: PackedStringArray = []
	for budget: String in [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS]:
		var limit := int(budgets.get(budget, 0))
		parts.append("%s %s" % [I18n.t(BUDGET_LABELS[budget]).to_lower(), ("%d min" % limit if budget == BUDGET_TIME else str(limit)) if limit > 0 else I18n.t("unlimited")])
	return ", ".join(parts)


## Presupuesto que agotó el run según `_close_reason`, o "".
func _closed_budget() -> String:
	for budget: String in [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS]:
		if _close_reason == BUDGET_CLOSE_REASON % budget:
			return budget
	return ""


## `_close_reason` (en inglés, para el agente) para la UI.
func _close_reason_text() -> String:
	var budget := _closed_budget()
	if budget.is_empty():
		return _close_reason
	return I18n.t(BUDGET_CLOSE_REASON) % I18n.t(BUDGET_LABELS[budget]).to_lower()


## «Aprobar spec» (D41): con `text` distinto del archivo, primero se guarda lo que editó el usuario.
func approve_spec(text: String = "") -> void:
	if phase != RunPhase.SPEC_REVIEW:
		return
	var edited := not text.strip_edges().is_empty() and text != files.read(files.spec_path())
	if edited:
		files.write(files.spec_path(), text)
	_add_activity("spec", I18n.t("Spec approved with the user's changes") if edited else I18n.t("Spec approved"))
	if separate_spec():
		_set_phase(RunPhase.RUNNING)
		_build_from_spec(edited)
		return
	_set_stage(RunStage.BUILDING)
	_set_phase(RunPhase.RUNNING)
	_run_turn(_harness("The spec is approved%s. Continue with the rest: make the plan from the spec and build." % (" with changes: reread it before making the plan" if edited else ""), HarnessPrompts.ONESHOT_SPEC_APPROVED))


## El usuario editó el plan: se manda como guía.
func edit_plan(lines: PackedStringArray) -> void:
	var items: PackedStringArray = []
	for i in lines.size():
		if not lines[i].strip_edges().is_empty():
			items.append("%d. %s" % [items.size() + 1, lines[i].strip_edges()])
	if not items.is_empty():
		guide(_harness("I updated the plan; continue with this one (reread it and update your plan tool):\n" + "\n".join(items), HarnessPrompts.ONESHOT_PLAN_EDIT))


## "Volver acá": pausa, restaura el checkpoint y recarga el editor. Devuelve "" o el error.
func restore(checkpoint_entry: Dictionary) -> String:
	if not checkpoints_enabled:
		return I18n.t("Checkpoints are turned off.")
	# Volver a un checkpoint en medio de una vuelta de QA la abandona (m13-15): no cuenta como
	# vuelta, y el próximo turno vuelve a la sesión del que construye (_run_turn).
	if phase == RunPhase.EVALUATING:
		_set_stage(RunStage.BUILDING)
		qa_round = qa_results.size()
	if _turn_exec != TurnExecState.IDLE:
		resume_task = str(checkpoint_entry.get("label", ""))
		_set_phase(RunPhase.PAUSED)
		controller.cancel()
		var cancel_deadline := Time.get_ticks_msec() + 5000
		while _turn_exec != TurnExecState.IDLE and Time.get_ticks_msec() < cancel_deadline:
			await get_tree().process_frame
		if _turn_exec != TurnExecState.IDLE:
			controller.stop()
			_set_turn_exec(TurnExecState.IDLE)
	var changed_paths: Variant = await _git(func() -> Variant: return await git.restore(checkpoint_entry))
	if changed_paths == null:
		return git.last_error
	if after_restore.is_valid():
		after_restore.call(changed_paths)
	resume_task = str(checkpoint_entry.get("label", ""))
	_add_activity("checkpoint", I18n.t("Went back to %s (%s) · %d files") % [checkpoint_entry.name, checkpoint_entry.label, (changed_paths as PackedStringArray).size()])
	if is_active():
		_set_phase(RunPhase.PAUSED)
	changed.emit()
	return ""


## "Aceptar todo": commit final en la rama del agente; el merge lo hace el usuario.
func accept_all() -> String:
	if not checkpoints_enabled:
		return I18n.t("Checkpoints are turned off: there is no agent branch.")
	if _turn_exec != TurnExecState.IDLE:
		controller.cancel()
	var ok: bool = await _git(func() -> Variant: return await git.accept(goal))
	if not ok:
		return git.last_error
	_add_activity("checkpoint", I18n.t("The branch %s is ready to merge (the harness doesn't merge or push)") % git.agent_branch)
	_finish(I18n.t("Changes accepted in %s.") % git.agent_branch)
	return ""


func changes_summary() -> Dictionary:
	if not checkpoints_enabled:
		return {}
	return await _git(func() -> Variant: return await git.changes_summary())


# --- turnos --------------------------------------------------------------------------------------

func _run_turn(text: String, blocks: Array = []) -> void:
	if _turn_exec != TurnExecState.IDLE:
		_push_guidance(text, blocks)
		return
	_set_turn_exec(TurnExecState.RUNNING)
	# Un turno del que construye con la sesión del evaluador abierta (la vuelta de QA se abandonó con
	# «Volver acá», o se guía con la evaluación en pausa): primero se vuelve a su sesión (m13-15).
	if not _generator_session_id.is_empty():
		_end_qa_role()
		var phase_before := phase
		var is_resume := text == _resume_prompt()
		var back := await _back_to_generator()
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if back == "new":
			# El resumen va delante: el prompt cambia, la etiqueta sigue (o es la del resumen).
			var label := controller.prompt_label(text)
			controller.unlabel_prompt(text)  # sale con el resumen delante: otro texto (next2 #26)
			text = _summary_prompt() if is_resume else _summary_prompt() + "\n\n" + text
			_harness(text, HarnessPrompts.ONESHOT_SUMMARY if is_resume or label.is_empty() else label)
		# Se pausó o se detuvo mientras volvía: el turno no sale. Lo que no es el prompt de retomar
		# (una guía, la corrección) queda en la cola para el próximo turno.
		if phase != phase_before:
			_set_turn_exec(TurnExecState.IDLE)
			if is_active() and (not is_resume or back == "new"):
				_push_guidance(text, blocks)
			return
		if back == "failed":
			_set_turn_exec(TurnExecState.IDLE)
			_finish(I18n.t("Couldn't reopen the session with the agent."))
			return
	report.count("turns")
	var turn_started := _elapsed_ms()
	_turn_tools = 0
	_loop_flagged_in_turn = false
	var first_entry := model.entry_mark()
	var progress_before := _progress()
	var reason: String = await controller.send_in_mode(SessionModel.HarnessMode.ONESHOT, text, blocks)
	var was_cancelling_to_continue := _turn_exec == TurnExecState.CANCELLING_TO_CONTINUE
	_set_turn_exec(TurnExecState.IDLE)
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_account_tokens(controller.last_turn_usage)
	var turn_ms := _elapsed_ms() - turn_started
	report.observe_turn(turn_started, turn_ms, reason, _turn_tools)
	var note := ""
	if TURN_END_NOTES.has(reason):
		note = " · " + I18n.t(TURN_END_NOTES[reason])
	elif reason.is_empty():
		note = " · " + I18n.t("couldn't send")
	elif reason != "end_turn":
		note = " · " + reason
	var turn_format := I18n.t("Turn %d · %s · %d tool") if _turn_tools == 1 else I18n.t("Turn %d · %s · %d tools")
	_add_activity("turn", turn_format % [report.turns.size(), RunReport.format_ms(turn_ms), _turn_tools] + note)
	if reason == "error" or reason.is_empty():
		report.count("turn_errors")
	var turn_text := controller.agent_text_since(first_entry)
	var new_checks: Array = FindingsParser.parse(turn_text).checks
	_merge_checks(new_checks)
	if phase == RunPhase.RUNNING:
		_on_loop(loops.observe_checks(new_checks), false)
	var summary := _summary_of(turn_text)
	if not summary.is_empty():
		_add_activity("agent", summary)
	if _progress() > progress_before:
		_idle_continues = 0
	if reason == "end_turn":
		_quota_checkpoint_done = false
	await _after_turn(reason, was_cancelling_to_continue)


func _after_turn(reason: String, continue_after_cancel: bool = false) -> void:
	match phase:
		RunPhase.CLOSING:
			_finish(_close_reason_text() if not _close_reason.is_empty() else I18n.t("Finished."))
			return
		RunPhase.FINISHED, RunPhase.PAUSED, RunPhase.PAUSED_QUOTA, RunPhase.WAITING_CONFIRM, RunPhase.IDLE:
			return
	if quota.is_limited():
		await _enter_limited()
		return
	if reason.is_empty():  # no se pudo mandar: la sesión no estaba lista
		resume_task = _task_name(_current_task)
		_set_phase(RunPhase.PAUSED)
		_add_activity("session", I18n.t("The agent wasn't ready for another turn: resume whenever you want"))
		return
	if reason == "error" and not controller.is_connected_to_agent():
		resume_task = _task_name(_current_task)
		_set_phase(RunPhase.PAUSED)
		_add_activity("session", I18n.t("The agent closed: resume whenever you want (a new session opens with the summary)"))
		return
	if not _close_reason.is_empty():
		_close()
		return
	if phase == RunPhase.RUNNING and quota.state == QuotaMonitor.QuotaState.PAUSE_SCHEDULED and reason != "cancelled":
		_pause_for_quota(_task_name(_next_pending()))
		return
	if not _guidance.is_empty():
		var next := _pop_guidance()
		_run_turn(next[0], next[1])
		return
	if reason == "cancelled":
		if continue_after_cancel:
			_run_turn(_harness(_resume_prompt(), HarnessPrompts.ONESHOT_RESUME))
		return
	if _stage == RunStage.SPEC_APPROVAL:
		if spec_review:
			_enter_spec_review()
		else:  # el spec de otro agente, sin revisión: pasa solo al constructor (m6-20)
			_add_activity("spec", I18n.t("Spec written: the builder takes over"))
			_build_from_spec(false)
		return
	if current_plan().is_empty():
		_after_turn_without_plan()
		return
	if _plan_pending() and _idle_continues < MAX_IDLE_CONTINUES:
		_idle_continues += 1
		_run_turn(_harness("Keep going with the plan: the next pending task is “%s”. Verify with run_scene, capture_game_frame and get_errors, and report the checks block." % _task_name(_next_pending()), HarnessPrompts.ONESHOT_NEXT_TASK))
		return
	_done(I18n.t("The agent finished the plan.") if not _plan_pending() else I18n.t("The agent stopped making progress on the plan."))


## Sin plan, lo que falta sale de los checks: el agente a veces cierra el turno a mitad de camino
## ("pruebo si add_node acepta…"). Termina cuando todos pasan o cuando deja de avanzar.
func _after_turn_without_plan() -> void:
	var open: PackedStringArray = []
	for check: Dictionary in checks:
		# Un check que rechazó el evaluador está abierto hasta que el agente reporta que lo arregló.
		var status: String = check.get("claimed", check.status)
		if status != "pass":
			open.append("“%s” (%s)" % [check.label, status])
	if not checks.is_empty() and open.is_empty():
		_done(I18n.t("The agent finished: all checks pass."))
		return
	if _idle_continues >= MAX_IDLE_CONTINUES:
		_done(I18n.t("The agent stopped making progress (no plan; some checks still don't pass).") if not open.is_empty() else I18n.t("The agent finished without reporting checks."))
		return
	_idle_continues += 1
	if open.is_empty():
		_run_turn(_harness("If anything in the goal is missing, keep going. If it's done, verify it with run_scene and capture_game_frame and report the checks block.", HarnessPrompts.ONESHOT_KEEP_GOING))
	else:
		_run_turn(_harness("Keep going with the goal: some checks still don't pass: %s. Verify with run_scene, capture_game_frame and get_errors, and report the checks block." % ", ".join(open), HarnessPrompts.ONESHOT_KEEP_GOING))


func _enter_spec_review() -> void:
	_set_phase(RunPhase.SPEC_REVIEW)
	if files.has_spec():
		_add_activity("spec", I18n.t("%s/%s is ready: review and approve it so the agent starts building") % [files.relative_dir(), OneShotFiles.SPEC])
	else:
		_add_activity("warning", I18n.t("The agent didn't write %s/%s. Ask it in the chat to write it, or approve to continue without a spec.") % [files.relative_dir(), OneShotFiles.SPEC])
	model.add_notice(I18n.t("One-shot · the spec is ready for review in the One-shot screen. To change it, tell the agent here what you want: it updates the spec and waits for your approval again."), ChatEntry.NoticeLevel.INFO)


func _close() -> void:
	_set_phase(RunPhase.CLOSING)
	_add_activity("budget", _close_reason_text())
	_run_turn(_harness("%s Don't continue with the plan: write the final report (what got done, what's missing and how to test it) and the checks block." % _close_reason, HarnessPrompts.ONESHOT_FINAL_REPORT))


func _finish(reason: String) -> void:
	_end_qa_role()
	if _stage == RunStage.EVALUATION:  # terminado no queda una vuelta para retomar
		_set_stage(RunStage.BUILDING)
	finish_reason = reason
	_timer.stop()
	_recovered_session_id = ""
	_add_activity("status", reason)
	_set_phase(RunPhase.FINISHED)
	model.set_project_mode({}, true)  # la pestaña vuelve a ser la de siempre
	store.prune()
	_write_report()


## Informe con lo medido (D39): se muestra en la pantalla y queda en `<id>.report.json`.
func _write_report() -> void:
	var data := {
		"id": run_id, "goal": goal, "finish_reason": finish_reason, "duration_ms": _elapsed_ms(),
		"budgets": budgets.duplicate(), "used": used.duplicate(), "checks": checks.duplicate(true),
		"files_dir": files.relative_dir(), "qa": qa_results.duplicate(true),
		"builder_mode": str(builder_mode.get("name", "")),
	}
	# changes_summary espera la cola de git: después, los checkpoints en curso ya están en la lista.
	data["changes"] = await changes_summary() if checkpoints_enabled else {}
	data["checkpoints"] = git.checkpoints.map(func(cp: Dictionary) -> Dictionary: return {"name": cp.name, "label": cp.label}) if checkpoints_enabled else []
	last_report = report.build(data)
	store.save_report(run_id, last_report)
	report_ready.emit()
	changed.emit()


func _on_permission_requested(request: SessionModel.PermissionRequest) -> void:
	if not is_active():
		return
	report.count("permissions_asked")
	request.resolved.connect(func(_outcome: Dictionary) -> void:
		if not request.was_allowed():
			report.count("permissions_denied")
	, CONNECT_ONE_SHOT)


## La elección de la etapa (STAGE_SPEC, STAGE_QA) si cambia algo respecto del constructor: otro
## perfil, otra cuenta u otro modelo. {} = la sesión de siempre.
func stage_agent(stage: String) -> Dictionary:
	var choice: Variant = stage_agents.get(stage)
	if not choice is Dictionary or str((choice as Dictionary).get("profile", "")).is_empty():
		return {}
	var model_choice: Variant = choice.get("model", {})
	var has_model := model_choice is Dictionary and not str((model_choice as Dictionary).get("value", "")).is_empty()
	return choice if has_model or not same_agent(choice, agent) else {}


## El spec lo escribe otro agente (m6-20): el run arranca con él y el constructor abre su sesión.
## También con el mismo agente y otro modelo: así el modelo del spec no queda para el resto del run.
func separate_spec() -> bool:
	return not stage_agent(STAGE_SPEC).is_empty()


## Mismo perfil y misma cuenta ("" = la del perfil). Sin perfil en `b` ({}: el de la pestaña), solo
## si `a` tampoco nombra uno.
static func same_agent(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("profile", "")) == str(b.get("profile", "")) and str(a.get("account", "")) == str(b.get("account", ""))


## Las elecciones por etapa guardadas: solo las que nombran un perfil, con texto.
static func saved_stage_agents(saved: Variant) -> Dictionary:
	var result := {}
	if not saved is Dictionary:
		return result
	for stage: String in [STAGE_SPEC, STAGE_QA]:
		var choice: Variant = (saved as Dictionary).get(stage)
		if choice is Dictionary and not str(choice.get("profile", "")).is_empty():
			var model_choice: Variant = choice.get("model", {})
			result[stage] = {
				"profile": str(choice.profile), "account": str(choice.get("account", "")), "label": str(choice.get("label", choice.profile)),
				"model": {"value": str(model_choice.get("value", "")), "name": str(model_choice.get("name", ""))} if model_choice is Dictionary and not str(model_choice.get("value", "")).is_empty() else {},
			}
	return result


func _choice_label(choice: Dictionary) -> String:
	var parts: PackedStringArray = [str(choice.get("label", choice.get("profile", "")))]
	var model_choice: Variant = choice.get("model", {})
	if model_choice is Dictionary and not str(model_choice.get("value", "")).is_empty():
		parts.append(str(model_choice.get("name", model_choice.value)))
	return " · ".join(parts)


func _open_with(choice: Dictionary, lost_id: String) -> bool:
	if not same_agent(choice, _open_choice):
		quota.forget_account()  # las ventanas medidas eran de la otra cuenta
		_open_choice = choice
	if not open_with_agent.is_valid():
		return await _restart_session(lost_id)
	return await open_with_agent.call(choice, lost_id)


## El modelo de la etapa, si eligió uno y el agente lo ofrece. No se recuerda: es solo de esa etapa.
func _apply_stage_model(choice: Dictionary) -> void:
	var wanted: Variant = choice.get("model", {})
	if not wanted is Dictionary or str((wanted as Dictionary).get("value", "")).is_empty():
		return
	var value := str(wanted.value)
	var option := model.model_option()
	if option.is_empty() or not ModeModels.offers(option, value):
		_add_activity("warning", I18n.t("%s doesn't offer the model «%s» now: it uses its own") % [str(choice.get("label", choice.profile)), str(wanted.get("name", value))])
		return
	if not await controller.set_config_option(str(option.get("id", "model")), value):
		_add_activity("warning", I18n.t("Couldn't switch to the model «%s»") % str(wanted.get("name", value)))


## El spec de otro agente está listo (aprobado o sin revisión): el constructor abre su sesión, nueva,
## con su agente, y arranca desde el spec (m6-20).
func _build_from_spec(edited: bool) -> void:
	_set_stage(RunStage.BUILDING)
	_builder_pending = 1 if edited else 0
	if not files.has_spec():
		_add_activity("warning", I18n.t("The spec's agent didn't write %s/%s: the builder writes it first") % [files.relative_dir(), OneShotFiles.SPEC])
	if not await _open_with(agent, ""):
		_finish(I18n.t("Couldn't open a session with the builder's agent."))
		return
	if not is_inside_tree() or phase != RunPhase.RUNNING:
		return  # Reanudar manda el prompt del constructor (_builder_pending)
	model.set_harness_mode(SessionModel.HarnessMode.ONESHOT)
	_apply_builder_mode()
	_builder_pending = -1
	_add_activity("session", I18n.t("The builder starts a new session from the spec"))
	_run_turn(_harness(builder_prompt(edited), HarnessPrompts.ONESHOT_SPEC_APPROVED))


func _restart_session(lost_id: String) -> bool:
	if not restart_session.is_valid():
		return false
	return await restart_session.call(lost_id)


func _resume_prompt() -> String:
	var task := resume_task if not resume_task.is_empty() else _task_name(_next_pending())
	var last := git.checkpoints.back() if checkpoints_enabled and not git.checkpoints.is_empty() else {}
	var where := "" if last.is_empty() else "; the state is in checkpoint %s (%s)" % [last.name, last.label]
	var handoff := " If you're missing context, reread spec.md and progress.md in %s." % files.dir() if files.has_spec() else ""
	if not references.is_empty():
		handoff += " The user's reference material: %s." % ", ".join(references)
	handoff += BoardTask.handoff_line(board_item, board_kind)
	if task.is_empty():
		return "Continue with the goal from where you left off%s.%s" % [where, handoff]
	return "Continue with the plan from the task “%s”%s.%s" % [task, where, handoff]


func _summary_prompt() -> String:
	var lines: PackedStringArray = ["We're resuming a One-shot that was interrupted.", "", initial_prompt(), ""]
	if files.has_spec():
		lines.append_array(["The handoff is in %s: read spec.md and progress.md (and the qa-*.md files, if any) before continuing; the spec is already written." % files.dir(), ""])
	lines.append("Plan so far:")
	for entry: Variant in current_plan():
		if entry is Dictionary:
			lines.append("- [%s] %s" % [entry.get("status", "pending"), entry.get("content", "")])
	if not checks.is_empty():
		lines.append("Checks:")
		for check: Dictionary in checks:
			lines.append("- [%s] %s" % [check.status, check.label])
	if checkpoints_enabled:
		lines.append("Checkpoints: " + ", ".join(git.checkpoints.map(func(cp: Dictionary) -> String: return "%s %s" % [cp.name, cp.label])))
	lines.append("")
	lines.append(_resume_prompt())
	return "\n".join(lines)


# --- plan, tool calls y checks --------------------------------------------------------------------

func _on_plan_changed(plan: Array) -> void:
	if not is_active() or model.replaying or phase == RunPhase.EVALUATING:  # el plan del evaluador no es el del run
		return
	if not plan.is_empty():
		_plan_snapshot = plan.duplicate(true)
		report.observe_plan(plan, _elapsed_ms())
	var in_progress := -1
	for i in plan.size():
		if plan[i] is Dictionary and str(plan[i].get("status", "")) == "in_progress":
			in_progress = i
			break
	if in_progress >= 0 and in_progress != _current_task:
		var previous := _current_task
		_current_task = in_progress
		var task := _task_name(in_progress)
		_add_activity("plan", I18n.t("Task %d: %s") % [in_progress + 1, task])
		if phase == RunPhase.RUNNING and quota.state == QuotaMonitor.QuotaState.PAUSE_SCHEDULED and previous >= 0:
			_pause_for_quota(task)
		elif checkpoints_enabled:
			_checkpoint(task)
	changed.emit()


func _on_tool_call_changed(call: ToolCall, _group: ChatEntry) -> void:
	if not is_active() or model.replaying or not call.is_finished():
		return
	var name := call.godot_tool_name()
	if name == "run_scene" and call.status == ToolCall.STATUS_COMPLETED and not _counted_playtests.has(call.id):
		_counted_playtests[call.id] = true
		used[BUDGET_PLAYTESTS] = int(used[BUDGET_PLAYTESTS]) + 1
		_add_activity("playtest", "Playtest #%d · %s" % [used[BUDGET_PLAYTESTS], _call_summary(call)])
		# Sin plan no hay tareas que marquen los checkpoints: se crea uno por playtest (D24).
		if current_plan().is_empty() and checkpoints_enabled and phase != RunPhase.EVALUATING:
			_checkpoint("Playtest #%d" % used[BUDGET_PLAYTESTS])
		_check_budgets()
	elif not name.is_empty() or call.status == ToolCall.STATUS_FAILED:
		_add_activity("tool", _one_line("%s · %s · %s" % [call.display_name(), RunReport.format_ms(call.duration_msec()), _call_summary(call)]))
	if call.status != ToolCall.STATUS_CANCELLED and not _loop_calls.has(call.id):
		_loop_calls[call.id] = true
		var failed := call.status == ToolCall.STATUS_FAILED
		report.observe_tool(RunReport.tool_label(call.title, name, call.tool_name, call.kind), failed, call.duration_msec())
		_turn_tools += 1
		if phase == RunPhase.RUNNING:
			_on_loop(loops.observe_call(call.title, call.kind, name, call.raw_input, failed), true)
	if not _captured_calls.has(call.id):
		for block: Variant in call.content:
			var inner: Variant = block.get("content") if block is Dictionary else null
			if inner is Dictionary and str(inner.get("type", "")) == "image":
				var image := _decode_image(str(inner.get("data", "")), str(inner.get("mimeType", "")))
				if image:
					_captured_calls[call.id] = true
					last_capture = image
					_capture_dirty = true
					last_capture_caption = "Playtest #%d · %s" % [maxi(int(used[BUDGET_PLAYTESTS]), 1), _elapsed_text()]
					changed.emit()


## El server MCP vio la misma llamada godot.* (o el mismo ciclo) con el mismo resultado varias veces
## en el turno (m11-79): cuenta como un loop más, con su huella.
func on_tool_loop(seen: Dictionary) -> void:
	if is_active() and phase == RunPhase.RUNNING and not model.replaying:
		_on_loop(loops.observe_guard(seen), true)


## Un loop (D38). La primera vez se corta el turno (si viene de tool calls) y se le pide otro
## enfoque; si la misma huella vuelve a aparecer, el run se pausa y espera al usuario.
func _on_loop(finding: Dictionary, mid_turn: bool) -> void:
	if finding.is_empty() or (mid_turn and _loop_flagged_in_turn):
		return
	if mid_turn:
		_loop_flagged_in_turn = true
	report.count("loops")
	if bool(finding.repeated):
		pause_note = I18n.t("One-shot paused: the agent is still in a loop (%s) even after being asked for another approach. Tell it in the chat how to continue, or resume whenever you want.") % finding.label
		resume_task = _task_name(_current_task)
		_set_phase(RunPhase.PAUSED)
		_add_activity("loop", I18n.t("Paused: %s again") % finding.label)
		model.add_notice(pause_note, ChatEntry.NoticeLevel.WARNING)
		if _turn_exec != TurnExecState.IDLE:
			controller.cancel()
		return
	_add_activity("loop", I18n.t("Possible loop: %s") % finding.label)
	model.add_notice(I18n.t("One-shot · possible loop: %s. Asking the agent for another approach.") % finding.label, ChatEntry.NoticeLevel.WARNING)
	_push_guidance(_harness("It looks like you're in a loop: %s. Don't repeat it the same way: think about why it doesn't work and try another approach (another solution, another file, or simplify the task). If something can't be solved, note it in the checks block and continue with the rest." % finding.text, HarnessPrompts.ONESHOT_LOOP))
	if mid_turn and _turn_exec != TurnExecState.IDLE:
		controller.cancel()  # la guía se manda al cortar el turno (_after_turn)
	changed.emit()


## Checks que reporta el agente que construye. Con evaluador, el estado de un check que ya evaluó
## (`verified`) lo decide el evaluador: el autorreporte queda como progreso (`claimed`).
func _merge_checks(new_checks: Array) -> void:
	report.observe_checks(new_checks)
	for check: Dictionary in new_checks:
		var found := false
		for existing: Dictionary in checks:
			if existing.label == check.label:
				if existing.get("verified", false):
					existing["claimed"] = check.status
				else:
					existing.merge(check, true)
				found = true
		if not found:
			checks.append(check)
	if not new_checks.is_empty():
		changed.emit()


func _account_tokens(usage: Dictionary) -> void:
	if usage.is_empty():
		return
	# Sin las lecturas de caché: cuestan una fracción y en una sesión larga dominarían la cuenta (D24).
	var tokens := int(usage.get("inputTokens", 0)) + int(usage.get("outputTokens", 0)) + int(usage.get("cachedWriteTokens", 0))
	used[BUDGET_TOKENS] = int(used[BUDGET_TOKENS]) + tokens
	_check_budgets()


# --- presupuestos y cuota ------------------------------------------------------------------------

func _tick() -> void:
	if _dirty and Time.get_ticks_msec() - _last_save_msec >= SAVE_INTERVAL_MS:
		_save()
	if phase in [RunPhase.RUNNING, RunPhase.CLOSING, RunPhase.EVALUATING]:
		used[BUDGET_TIME] = float(used[BUDGET_TIME]) + TICK_S
		_check_budgets()
	_check_quota_pause()
	if _reserve_pending and phase in [RunPhase.PAUSED_QUOTA, RunPhase.LIMITED] and _turn_exec == TurnExecState.IDLE and not is_git_busy():
		_reserve_pending = false
		_switch_to_reserve()
	match phase:
		RunPhase.LIMITED:
			if quota.retry_due():
				_on_quota_back(I18n.t("Quota: the window reset") if quota.limited_until > 0 else I18n.t("Quota: time for a retry"))
		RunPhase.PAUSED_QUOTA:
			var now := int(Time.get_unix_time_from_system())
			if quota.state in [QuotaMonitor.QuotaState.NORMAL, QuotaMonitor.QuotaState.WARNING] or (quota_resume_at > 0 and now >= quota_resume_at):
				_on_quota_back(I18n.t("Quota: available again"))
	changed.emit()


func _check_budgets() -> void:
	if phase != RunPhase.RUNNING:
		return
	for budget: String in [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS]:
		var ratio := budget_ratio(budget)
		if ratio >= 1.0 and _close_reason.is_empty():
			_close_reason = BUDGET_CLOSE_REASON % budget
			_add_activity("budget", _close_reason_text())
			if _turn_exec != TurnExecState.IDLE:
				controller.cancel()
			else:
				_close()
			return
		if ratio >= WARN_RATIO and not _warned.has(budget):
			_warned[budget] = true
			var text := I18n.t("%s: %d %% of the budget.") % [I18n.t(BUDGET_LABELS[budget]), roundi(ratio * 100.0)]
			_add_activity("budget", text)
			model.add_notice(I18n.t("One-shot · %s") % text, ChatEntry.NoticeLevel.WARNING)


## Umbral de pausa (spec §10.1): no corta la tarea en curso. Pausa al empezar la siguiente (con su
## checkpoint) o al terminar el turno, lo que llegue primero; si ninguna llega a tiempo, la red de
## _check_quota_pause corta el turno a mitad de la tarea.
func _pause_for_quota(next_task: String, mid_task: bool = false) -> void:
	resume_task = next_task
	quota_resume_at = quota.pause_resets_at()
	if quota_resume_at <= 0:
		quota_resume_at = int(Time.get_unix_time_from_system()) + PAUSE_RETRY_S
	_quota_scheduled_msec = 0
	_set_phase(RunPhase.PAUSED_QUOTA)
	report.count("quota_pauses")
	var percent := roundi(quota.max_utilization() * 100.0)
	if mid_task:
		_add_activity("quota", I18n.t("Quota at %d %%: the task wasn't finishing, cutting the turn and pausing") % percent)
	elif next_task.is_empty():
		_add_activity("quota", I18n.t("Quota at %d %%: pausing when the turn ends") % percent)
	else:
		_add_activity("quota", I18n.t("Quota at %d %%: pausing before “%s”") % [percent, next_task])
	if checkpoints_enabled:
		_checkpoint(next_task if not next_task.is_empty() else "Quota pause", "-quota" if mid_task else "")
	_reserve_pending = reserve_accounts
	if _turn_exec != TurnExecState.IDLE:
		controller.cancel()


## Red de la pausa por cuota: si la tarea o el turno no terminan en quota_pause_grace_s, o la
## cuota llega a QUOTA_PAUSE_HARD, se corta el turno y se pausa a mitad de la tarea.
func _check_quota_pause() -> void:
	if phase != RunPhase.RUNNING or quota.state != QuotaMonitor.QuotaState.PAUSE_SCHEDULED:
		_quota_scheduled_msec = 0
		return
	if _quota_scheduled_msec == 0:
		_quota_scheduled_msec = Time.get_ticks_msec()
	var waited_s := (Time.get_ticks_msec() - _quota_scheduled_msec) / 1000.0
	if waited_s >= quota_pause_grace_s or quota.max_utilization() >= QUOTA_PAUSE_HARD:
		_pause_for_quota(_task_name(_next_pending()), true)


## Cuándo se pausa por cuota, para el banner: al terminar la tarea o el turno, como mucho en
## los minutos que quedan de la espera. "" si no hay pausa programada.
func quota_pause_text() -> String:
	if quota.state != QuotaMonitor.QuotaState.PAUSE_SCHEDULED or phase != RunPhase.RUNNING:
		return ""
	var left := quota_pause_grace_s
	if _quota_scheduled_msec > 0:
		left = maxi(quota_pause_grace_s - int((Time.get_ticks_msec() - _quota_scheduled_msec) / 1000.0), 0)
	return I18n.t("Quota at %d %%: the One-shot pauses when the current task or turn ends (if they don't end within %s, it cuts the turn and pauses anyway)") % [
		roundi(quota.max_utilization() * 100.0), QuotaMonitor.format_duration(left)]


## Límite a mitad de turno: tool calls pendientes → cancelled, cpN-quota y "Limitado".
func _enter_limited() -> void:
	model.cancel_unfinished_tool_calls()
	resume_task = _task_name(_current_task) if _current_task >= 0 else _task_name(_next_pending())
	_set_phase(RunPhase.LIMITED)
	report.count("limited")
	quota_resume_at = quota.limited_until
	_reserve_pending = reserve_accounts
	if quota.limited_until > 0:
		var until := Time.get_time_string_from_unix_time(quota.limited_until + int(Time.get_time_zone_from_system().get("bias", 0)) * 60).left(5)
		_add_activity("quota", I18n.t("Plan limit reached until %s") % until)
	else:
		_add_activity("quota", I18n.t("Plan limit reached, with no reset time (retries at 5, 10, 20 and every 60 min)"))
	if checkpoints_enabled and not _quota_checkpoint_done:
		_quota_checkpoint_done = true
		await _checkpoint(resume_task, "-quota")


## Cadena de reserva (m6-21): con el turno ya cortado, pasa a la primera cuenta del mismo agente que
## no está agotada ni en el umbral de pausa, y retoma la misma sesión. Si no queda ninguna, el run
## sigue en pausa esperando la cuota, como sin la cadena.
func _switch_to_reserve() -> void:
	var choices: Array[Dictionary] = account_choices.call() if account_choices.is_valid() else [] as Array[Dictionary]
	var next := AccountChoices.next_available(choices, true)
	if next.is_empty():
		if choices.filter(func(choice: Dictionary) -> bool: return bool(choice.same_agent)).size() > 1:
			_add_activity("quota", I18n.t("No reserve account left with quota: waiting for the reset"))
		return
	report.count("reserve_switches")
	var from := _account_name(controller.profile()) if controller.profile() else ""
	switch_account(next.profile, I18n.t("Quota: %s ran out, continuing with %s") % [from, _account_name(next.profile)])


## `text`: por qué se retoma, para la actividad.
func _on_quota_back(text: String) -> void:
	_add_activity("quota", text)
	if resume_auto:
		resume()
	else:
		_set_phase(RunPhase.WAITING_CONFIRM)


# --- evaluador (D55) -------------------------------------------------------------------------------

## El agente da el objetivo por cumplido (o dejó de avanzar). Si quedan vueltas de QA y
## presupuesto, evalúa un agente aparte; si no, termina.
func _done(reason: String) -> void:
	if qa_max_rounds > 0 and qa_round < qa_max_rounds and _budget_left():
		_done_reason = reason
		await _evaluate()
		return
	_finish(reason)


## Una vuelta de QA: sesión nueva del agente (sin el contexto del que construye), con permisos de
## solo lectura más correr el juego, y el prompt escéptico con la rúbrica.
func _evaluate() -> void:
	if _stage != RunStage.EVALUATION:  # una vuelta cortada se repite con el mismo número
		qa_round += 1
	_set_stage(RunStage.EVALUATION)
	_idle_continues = 0
	pause_note = ""
	_set_phase(RunPhase.EVALUATING)
	_add_activity("qa", I18n.t("QA round %d: an independent evaluator plays and checks the game") % qa_round)
	if not controller.is_connected_to_agent() and not await _restart_session(_saved_session_id()):
		_finish(I18n.t("Couldn't open a session with the agent."))
		return
	_recovered_session_id = ""
	if not is_inside_tree() or phase != RunPhase.EVALUATING:  # se pausó mientras abría la sesión
		return
	if _generator_session_id.is_empty():
		_generator_session_id = model.session_id
	controller.policy.restrictions = QA_RESTRICTIONS.duplicate()
	controller.mode_rules_override = QA_MODE_RULES
	model.set_project_mode({}, true)  # el evaluador, como siempre
	var qa_agent := stage_agent(STAGE_QA)
	var opened: bool
	if not qa_agent.is_empty() and not same_agent(qa_agent, agent):
		# Otro agente u otra cuenta (m6-20): otro proceso, y la vuelta relanza el del constructor.
		_qa_other_agent = true
		_add_activity("session", I18n.t("The evaluator is %s") % _choice_label(qa_agent))
		opened = await _open_with(qa_agent, "")
	else:
		opened = await controller.open_session_keeping_previous()
	if not is_inside_tree() or phase != RunPhase.EVALUATING:
		_end_qa_role()
		return
	model.set_harness_mode(SessionModel.HarnessMode.ONESHOT)
	if opened and not qa_agent.is_empty():
		await _apply_stage_model(qa_agent)
	if not opened:
		_end_qa_role()
		_add_activity("warning", I18n.t("Couldn't open the evaluator's session"))
		await _back_to_generator()
		_finish(_done_reason)
		return
	var turn := await _run_qa_turn(_harness(qa_prompt(), HarnessPrompts.ONESHOT_QA))
	if not is_inside_tree():
		return
	await _after_qa(str(turn.reason), str(turn.text), turn.get("audit", ReviewStore.playtest_audit([], false)))


func qa_prompt() -> String:
	var lines: PackedStringArray = [
		"%s · round %d of at most %d" % [QA_MARKER, qa_round, qa_max_rounds],
		"",
		"Another agent built this game and says it is done. You are the QA evaluator: you did not build it, and builders are lenient with their own work. Be skeptical: find what does not work before anyone else does.",
		"Goal: %s" % goal,
	]
	if not references.is_empty():
		lines.append("The user's reference material, to check the game against (the goal wins where they disagree):")
		lines.append_array(_reference_lines())
	if files.has_spec():
		lines.append("The spec is in %s and the builder's notes in %s: treat the notes as claims to verify, not facts." % [files.spec_path(), files.progress_path()])
	if qa_round > 1 and FileAccess.file_exists(files.qa_path(qa_round - 1)):
		lines.append("The previous QA report is %s: check that each of its problems is really fixed, then look for new ones." % files.qa_path(qa_round - 1))
	lines.append_array([
		"",
		"How to evaluate:",
		"- Play it like a user: godot.run_scene with inputs, continue_on_error: true and film_fps: 4, godot.game_input for live keys, actions and clicks, godot.capture_game_frame to look at it, and godot.game_tree, godot.game_get and godot.game_wait to verify facts (the score went up, the enemy died, the level changed) instead of guessing from a frame.",
		"- Read the code and the scenes, and check godot.get_errors.",
		"- Do not change anything: edits, project settings and shell commands are denied. Report problems; the builder fixes them.",
		"- If you found a problem, it fails. Do not talk yourself into approving it.",
		"- Detector lines in tool results are things the game did wrong while you were not looking: check them.",
		"- A report without having played does not count.",
		"- A check you could not test is not a pass: mark it fail and say in its detail that you could not test it.",
	])
	lines.append_array(ReviewStore.PLAY_RULES)
	var memory := PlaytestMemory.new().brief()
	if not memory.is_empty():
		lines.append(memory)
	lines.append_array([
	])
	if not checks.is_empty():
		lines.append_array(["", "Checks the builder reported (decide each one yourself, keeping the same label):"])
		for check: Dictionary in checks:
			lines.append("- %s (builder says: %s)" % [check.label, check.get("claimed", check.status)])
	lines.append_array([
		"",
		GameCriteria.evaluator_rubric(criteria),
		"",
		"Answer with your report and one ```json block: {\"checks\":[{\"label\",\"status\":\"pass|fail\",\"detail\"}], \"scores\":[{\"criterion\",\"score\",\"reason\"}], \"findings\":[{\"title\",\"body\":\"what fails and how to reproduce it\",\"path\":\"res://… where (if you know)\",\"line\",\"severity\":\"bug|order|perf|style\"}]}. Add a check for each problem you find that no check covers.",
	])
	return "\n".join(lines)


func _run_qa_turn(text: String) -> Dictionary:
	_set_turn_exec(TurnExecState.RUNNING)
	report.count("turns")
	report.count("qa_turns")
	var turn_started := _elapsed_ms()
	_turn_tools = 0
	_loop_flagged_in_turn = false
	var first_entry := model.entry_mark()
	var reason: String = await controller.send_in_mode(SessionModel.HarnessMode.ONESHOT, text)
	_set_turn_exec(TurnExecState.IDLE)
	if not is_instance_valid(self) or not is_inside_tree():
		return {"reason": "", "text": ""}
	_account_tokens(controller.last_turn_usage)
	var turn_ms := _elapsed_ms() - turn_started
	report.observe_turn(turn_started, turn_ms, reason, _turn_tools)
	var turn_format := I18n.t("QA turn · %s · %d tool") if _turn_tools == 1 else I18n.t("QA turn · %s · %d tools")
	_add_activity("turn", turn_format % [RunReport.format_ms(turn_ms), _turn_tools])
	return {"reason": reason, "text": controller.agent_text_since(first_entry), "audit": ReviewStore.playtest_audit(controller.tool_calls_since(first_entry), false)}


func _after_qa(reason: String, text: String, audit: Dictionary) -> void:
	if phase != RunPhase.EVALUATING:  # se pausó o se detuvo durante la evaluación
		_end_qa_role()
		return
	if reason != "end_turn":
		_end_qa_role()
		if quota.is_limited():
			await _enter_limited()
			return
		resume_task = ""
		_set_phase(RunPhase.PAUSED)
		_add_activity("session", I18n.t("The evaluator's turn didn't finish: “Resume” evaluates again"))
		return
	var parsed := FindingsParser.parse(text, controller.cwd)
	var verdict := GameCriteria.verdict(parsed.scores, criteria)
	var failing_checks: Array = parsed.checks.filter(func(check: Dictionary) -> bool: return check.status != "pass")
	# Un veredicto sin haber jugado no cuenta (m16-04), pase o falle: el generador no tiene nada que arreglar.
	var reported: bool = not parsed.checks.is_empty() or not parsed.scores.is_empty()
	var conclusive: bool = reported and audit.played
	var passed: bool = conclusive and failing_checks.is_empty() and bool(verdict.passed)
	var qa_file := files.qa_path(qa_round)
	files.write(qa_file, "# QA %d\n\n%s\n%s" % [qa_round, text.strip_edges(), _qa_audit_text(audit)])
	if conclusive:
		_apply_qa_checks(parsed.checks)
	var failing_criteria: Array = verdict.failing.map(func(item: Dictionary) -> String: return "%s %s/%d" % [item.name, _score_text(item.score), item.threshold])
	failing_criteria.append_array(Array(verdict.missing).map(func(id: String) -> String: return "%s (%s)" % [id, I18n.t("no score")]))
	qa_results.append({
		"round": qa_round, "passed": passed, "weighted": verdict.weighted,
		"failing_checks": failing_checks.map(func(check: Dictionary) -> String: return str(check.label)),
		"failing_criteria": failing_criteria, "findings": parsed.findings.size(),
		"file": qa_file.trim_prefix(files.project_root).trim_prefix("/"),
	})
	if conclusive:
		report.observe_checks(parsed.checks)
	_end_qa_role()
	if reported and not conclusive:
		_add_activity("warning", I18n.t("QA round %d: the evaluator gave a verdict without playing the game") % qa_round)
	elif not conclusive:
		_add_activity("warning", I18n.t("QA round %d: the evaluator didn't report checks or scores") % qa_round)
	elif passed:
		_add_activity("qa", I18n.t("QA round %d: passes (weighted score %s)") % [qa_round, _score_text(verdict.weighted)])
	else:
		var problems: PackedStringArray = []
		problems.append_array(PackedStringArray(qa_results.back().failing_checks))
		problems.append_array(PackedStringArray(failing_criteria))
		_add_activity("qa", I18n.t("QA round %d: doesn't pass · %s") % [qa_round, ", ".join(problems)])
		for finding: Dictionary in parsed.findings.slice(0, QA_ACTIVITY_FINDINGS):
			_add_activity("qa", "%s · %s%s" % [finding.severity, finding.title, " (%s:%d)" % [finding.path.get_file(), finding.line] if int(finding.line) > 0 else " (%s)" % finding.path.get_file()])
	changed.emit()
	# Con el veredicto guardado la vuelta terminó: una pausa de acá en adelante no la repite (m13-16).
	_set_stage(RunStage.BUILDING)
	var finish_text := ""
	if not conclusive:
		finish_text = I18n.t("%s The evaluator couldn't reach a verdict (see %s).") % [_done_reason, qa_results.back().file]
	elif passed:
		finish_text = I18n.t("QA round %d: the game passes.") % qa_round
	elif qa_round >= qa_max_rounds or not _budget_left():
		finish_text = I18n.t("QA round %d: the game doesn't pass yet (see %s).") % [qa_round, qa_results.back().file]
	var back := await _back_to_generator()
	if not is_inside_tree() or not is_active():
		return
	if finish_text.is_empty() and back == "failed" and phase == RunPhase.EVALUATING:
		finish_text = I18n.t("QA round %d: the game doesn't pass yet (see %s).") % [qa_round, qa_results.back().file]
	if not finish_text.is_empty():  # el veredicto cierra el run, aunque se haya pausado mientras volvía
		_finish(finish_text)
		return
	var fix := _fix_prompt(failing_checks, verdict, parsed)
	if back == "new":
		fix = _summary_prompt() + "\n\n" + fix
	_harness(fix, HarnessPrompts.ONESHOT_QA_FIX)
	if phase != RunPhase.EVALUATING:  # se pausó mientras volvía: la corrección sale al retomar
		_guidance.push_front(fix)
		_guidance_blocks.push_front([])
		_add_activity("qa", I18n.t("QA round %d: the fixes are sent to the builder when the run resumes") % qa_round)
		return
	_set_phase(RunPhase.RUNNING)
	_run_turn(fix)


## Lo que el harness vio en el turno del evaluador, para el informe (m16-04).
static func _qa_audit_text(audit: Dictionary) -> String:
	var lines: PackedStringArray = []
	if not audit.played:
		lines.append("\n## Harness\n\nThe evaluator never played the game: this report doesn't count.")
	if not (audit.changes as PackedStringArray).is_empty():
		lines.append("\n## May have changed the game directly, not by playing\n")
		for change: String in audit.changes:
			lines.append("- " + change)
	if not (audit.detectors as Array).is_empty():
		lines.append("\n## The detectors saw\n")
		for finding: Dictionary in audit.detectors:
			lines.append("- " + str(finding.title))
	return "\n".join(lines) + "\n" if not lines.is_empty() else ""


## Los checks del evaluador mandan: pasan a `verified` y el autorreporte queda en `claimed`.
func _apply_qa_checks(qa_checks: Array) -> void:
	for check: Dictionary in qa_checks:
		var found := false
		for existing: Dictionary in checks:
			if existing.label == check.label:
				existing.erase("claimed")
				existing.merge(check, true)
				existing["verified"] = true
				found = true
		if not found:
			var added := check.duplicate()
			added["verified"] = true
			checks.append(added)


## El turno de corrección para el agente que construye.
func _fix_prompt(failing_checks: Array, verdict: Dictionary, parsed: Dictionary) -> String:
	var lines: PackedStringArray = [
		"QA round %d: an independent evaluator played the game and it doesn't pass yet. Fix these problems, verify each fix (run_scene, and game_get or game_wait to check facts), update %s and report the checks block. The full report is in %s." % [qa_round, files.progress_path(), files.qa_path(qa_round)],
	]
	if not failing_checks.is_empty():
		lines.append_array(["", "Checks that fail:"])
		for check: Dictionary in failing_checks:
			lines.append("- %s%s" % [check.label, ": " + str(check.detail) if not str(check.get("detail", "")).is_empty() else ""])
	var reasons := {}
	for score: Dictionary in parsed.scores:
		reasons[GameCriteria.match_id(str(score.criterion), criteria)] = str(score.get("reason", ""))
	if not verdict.failing.is_empty() or not verdict.missing.is_empty():
		lines.append_array(["", "Criteria below the minimum:"])
		for item: Dictionary in verdict.failing:
			lines.append("- %s: %s of %d. %s" % [item.name, _score_text(item.score), item.threshold, reasons.get(item.id, "")])
	if not parsed.findings.is_empty():
		lines.append_array(["", "Findings:"])
		for finding: Dictionary in parsed.findings:
			var where: String = finding.path + (":%d" % finding.line if int(finding.line) > 0 else "")
			lines.append("- [%s] %s (%s): %s" % [finding.severity, finding.title, where, finding.body])
	return "\n".join(lines)


## Vuelve a la sesión del agente que construye: "loaded" (session/load), "new" (sesión nueva, va
## con el resumen) o "failed".
func _back_to_generator() -> String:
	var session_id := _generator_session_id
	_generator_session_id = ""
	var other := _qa_other_agent
	_qa_other_agent = false
	if session_id.is_empty():
		return "loaded"
	var back: bool
	if other:
		back = await _open_with(agent, session_id)
	else:
		back = await _restart_session(session_id)
	if not back:
		_add_activity("warning", I18n.t("Couldn't go back to the builder's session"))
		return "failed"
	model.set_harness_mode(SessionModel.HarnessMode.ONESHOT)
	_apply_builder_mode()
	if model.session_id == session_id:
		_add_activity("session", I18n.t("Back to the builder's session"))
		return "loaded"
	_add_activity("session", I18n.t("Back to the builder: opened a new session with the plan summary"))
	return "new"


func _end_qa_role() -> void:
	controller.policy.restrictions = {}
	controller.mode_rules_override = ""


## Pone la capa del modo del proyecto del constructor (m11-39), sin cambiar el modo One-shot.
func _apply_builder_mode() -> void:
	model.set_project_mode(builder_mode, true)


func _on_project_mode_denied(what: String, mode_name: String) -> void:
	if is_active():
		report.add_mode_denial(what, mode_name)


## La sesión que se guarda para retomar: la del agente que construye, también mientras evalúa.
func _saved_session_id() -> String:
	if not _recovered_session_id.is_empty():
		return _recovered_session_id
	return _generator_session_id if not _generator_session_id.is_empty() else model.session_id


func _budget_left() -> bool:
	return [BUDGET_TIME, BUDGET_TOKENS, BUDGET_PLAYTESTS].all(func(budget: String) -> bool: return budget_ratio(budget) < 1.0)


static func _score_text(value: Variant) -> String:
	var number := float(value)
	return str(int(number)) if is_equal_approx(number, roundf(number)) else "%.1f" % number


# --- persistencia (D37) ---------------------------------------------------------------------------

## El editor se cierra o se deshabilita el plugin con el run en curso: queda guardado como estaba,
## para retomarlo al volver (en lugar de darlo por terminado).
func suspend() -> void:
	if not is_active():
		return
	_save()
	_suspended = true
	_timer.stop()


## Carga el último run si quedó a medias. Queda en pausa: «Retomar» reabre su sesión.
func restore_interrupted() -> bool:
	if is_active():
		return false
	var data := store.load_interrupted()
	if data.is_empty():
		return false
	_apply(data)
	return true


func to_dict() -> Dictionary:
	return {
		"id": run_id,
		"active": is_active(),
		"phase": PHASE_LABELS[phase],
		"phase_id": RunPhase.keys()[phase],
		"quota_resume_at": quota_resume_at,
		"goal": goal,
		"references": Array(references),
		"budgets": budgets,
		"used": used,
		"checkpoints_enabled": checkpoints_enabled,
		"git": {"base_branch": git.base_branch, "base_sha": git.base_sha, "agent_branch": git.agent_branch, "checkpoints": git.checkpoints},
		"checks": checks,
		"activity": activity,
		"plan": _plan_snapshot,
		"current_task": _current_task,
		"resume_task": resume_task if not resume_task.is_empty() else _task_name(_current_task),
		"guidance": _guidance,
		"user_guidance": _user_guidance,
		"close_reason": _close_reason,
		"finish_reason": finish_reason,
		"warned": _warned,
		"pause_note": pause_note,
		"spec_review": spec_review,
		"builder_mode": builder_mode,
		"agent": agent,
		"stage_agents": stage_agents,
		"builder_pending": _builder_pending,
		"stage": RunStage.keys()[_stage],
		"qa_round": qa_round,
		"qa_results": qa_results,
		"report": report.to_dict(),
		"session_id": _saved_session_id(),
		"elapsed_ms": _elapsed_ms(),
		"capture_caption": last_capture_caption,
		"board_item": board_item,
		"board_kind": board_kind,
	}


## El modo del constructor guardado: del JSON vuelve con listas comunes, así que se normaliza como un
## modo leído (m11-39). Uno roto o ausente queda en {} (sin capa).
static func saved_builder_mode(saved: Variant) -> Dictionary:
	if not saved is Dictionary or (saved as Dictionary).is_empty():
		return {}
	var fields: Dictionary = (saved as Dictionary).duplicate()
	var path := str(fields.get("path", ""))
	for key: String in ["path", "slug"]:
		fields.erase(key)
	return ProjectModes.from_data(fields, path).mode


## El agente guardado: {profile, account} con texto, o {} si falta o está roto.
static func saved_agent(saved: Variant) -> Dictionary:
	if not saved is Dictionary or str((saved as Dictionary).get("profile", "")).is_empty():
		return {}
	return {"profile": str(saved.profile), "account": str(saved.get("account", ""))}


func _apply(data: Dictionary) -> void:
	run_id = str(data.id)
	goal = str(data.get("goal", ""))
	references = PackedStringArray(data.get("references", []))
	budgets.merge(data.get("budgets", {}) as Dictionary, true)
	var saved_used: Dictionary = data.get("used", {})
	used = {BUDGET_TIME: float(saved_used.get(BUDGET_TIME, 0)), BUDGET_TOKENS: int(saved_used.get(BUDGET_TOKENS, 0)), BUDGET_PLAYTESTS: int(saved_used.get(BUDGET_PLAYTESTS, 0))}
	checkpoints_enabled = bool(data.get("checkpoints_enabled", false))
	var saved_git: Dictionary = data.get("git", {})
	git.base_branch = str(saved_git.get("base_branch", ""))
	git.base_sha = str(saved_git.get("base_sha", ""))
	git.agent_branch = str(saved_git.get("agent_branch", ""))
	git.checkpoints.assign(saved_git.get("checkpoints", []))
	checks.assign(data.get("checks", []))
	activity.assign(data.get("activity", []))
	_plan_snapshot = data.get("plan", []) if data.get("plan") is Array else []
	_current_task = int(data.get("current_task", -1))
	resume_task = str(data.get("resume_task", ""))
	_guidance.assign(data.get("guidance", []))
	_guidance_blocks.clear()
	for _i in _guidance.size():
		_guidance_blocks.append([])
	_user_guidance.assign(data.get("user_guidance", []))
	# Lo que no escribió el usuario lo puso el harness: al reabrir no se sabe qué era (m12-44).
	for text: String in _guidance:
		if not _user_guidance.has(text):
			_harness(text, HarnessPrompts.ONESHOT)
	_close_reason = str(data.get("close_reason", ""))
	_warned = data.get("warned", {}) if data.get("warned") is Dictionary else {}
	pause_note = str(data.get("pause_note", ""))
	files.run_id = run_id
	spec_review = bool(data.get("spec_review", false))
	builder_mode = saved_builder_mode(data.get("builder_mode", {}))
	board_item = str(data.get("board_item", ""))
	board_kind = "milestone" if data.get("board_kind") == "milestone" else "task"
	agent = saved_agent(data.get("agent", {}))
	stage_agents = saved_stage_agents(data.get("stage_agents", {}))
	_qa_other_agent = false
	_builder_pending = int(data.get("builder_pending", -1))
	_open_choice = {}  # no se sabe con cuál quedó: el próximo cambio olvida la cuota
	_set_stage(_saved_stage(data), true)
	qa_round = int(data.get("qa_round", 0))
	qa_results.assign(data.get("qa_results", []))
	_generator_session_id = ""
	report.apply(data.get("report", {}) if data.get("report") is Dictionary else {})
	last_report = {}
	_recovered_session_id = str(data.get("session_id", ""))
	_started_msec = Time.get_ticks_msec() - int(data.get("elapsed_ms", 0))
	last_capture = store.load_capture(run_id)
	last_capture_caption = str(data.get("capture_caption", ""))
	finish_reason = ""
	_idle_continues = 0
	_suspended = false
	recovered = true
	_phase_since_ms = 0  # el tiempo antes de la carga no es espera de la fase cargada
	# Un run que esperaba la cuota sigue esperándola: retoma solo cuando se reinicia la ventana.
	quota_resume_at = int(data.get("quota_resume_at", 0))
	var waiting_quota := str(data.get("phase_id", "")) in ["LIMITED", "PAUSED_QUOTA"]
	if waiting_quota and quota_resume_at > int(Time.get_unix_time_from_system()):
		_set_phase(RunPhase.PAUSED_QUOTA)
		var at := Time.get_time_string_from_unix_time(quota_resume_at + int(Time.get_time_zone_from_system().get("bias", 0)) * 60).left(5)
		if resume_task.is_empty():
			_add_activity("session", I18n.t("The editor closed while the One-shot was waiting for quota: it resumes on its own at %s (“Resume” or “Switch account” to skip the wait).") % at)
		else:
			_add_activity("session", I18n.t("The editor closed while the One-shot was waiting for quota: it resumes on its own at %s and continues from “%s” (“Resume” or “Switch account” to skip the wait).") % [at, resume_task])
	else:
		quota_resume_at = 0
		_set_phase(RunPhase.PAUSED)
		if resume_task.is_empty():
			_add_activity("session", I18n.t("The editor closed while the One-shot was running. “Resume” reopens the agent's session."))
		else:
			_add_activity("session", I18n.t("The editor closed while the One-shot was running. “Resume” reopens the agent's session and continues from “%s”.") % resume_task)
	_timer.start()
	restored.emit()
	changed.emit()
	_save()


## La etapa de un run guardado. Los guardados de antes de m13-12 no tienen `stage`: sale de
## `awaiting_spec` y `resume_qa`.
static func _saved_stage(data: Dictionary) -> RunStage:
	var saved := str(data.get("stage", ""))
	if RunStage.has(saved):
		return RunStage[saved]
	if bool(data.get("resume_qa", false)):
		return RunStage.EVALUATION
	if bool(data.get("awaiting_spec", false)):
		return RunStage.SPEC_APPROVAL
	return RunStage.BUILDING


func _save() -> void:
	if _suspended or run_id.is_empty() or not store.is_enabled():
		return
	_dirty = false
	_last_save_msec = Time.get_ticks_msec()
	store.save(to_dict(), last_capture if _capture_dirty else null)
	_capture_dirty = false


func _exit_tree() -> void:
	if _dirty:
		_save()


# --- auxiliares ------------------------------------------------------------------------------------

func _checkpoint(label: String, suffix: String = "") -> void:
	var entry: Dictionary = await _git(func() -> Variant: return await git.checkpoint(label, suffix))
	if entry.is_empty():
		_add_activity("warning", I18n.t("Couldn't create the checkpoint: %s") % git.last_error)
	else:
		_add_activity("checkpoint", "%s: %s" % [entry.name, entry.label])
	changed.emit()


## Las operaciones git van de a una, en orden.
func _git(operation: Callable) -> Variant:
	_git_pending += 1
	var deadline := Time.get_ticks_msec() + 65000
	while _git_busy and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if _git_busy:
		_git_pending -= 1
		return null
	_git_busy = true
	var result: Variant = await operation.call()
	_git_busy = false
	_git_pending -= 1
	return result


func _set_turn_exec(next: TurnExecState) -> void:
	if _turn_exec == next:
		return
	if not next in TURN_EXEC_STATE_TRANSITIONS.get(_turn_exec, []):
		var msg := "TurnExecState: unexpected transition %s -> %s" % [TurnExecState.keys()[_turn_exec], TurnExecState.keys()[next]]
		if controller and controller.agent_log:
			controller.agent_log.add(AgentLog.CH_STATE, msg)
		else:
			push_warning(msg)
	_turn_exec = next


## El único lugar donde cambia `phase`: guarda el run, avisa a la UI y mide las esperas.
func _set_phase(value: RunPhase) -> void:
	if phase == value:
		return
	if not phase_transition_expected(phase, value):
		_note_unexpected_transition("phase", RunPhase.keys()[phase], RunPhase.keys()[value])
	var wait_kind: String = WAIT_KINDS.get(phase, "")
	if not wait_kind.is_empty() and _phase_since_ms > 0:
		report.add_wait(wait_kind, Time.get_ticks_msec() - _phase_since_ms)
	_phase_since_ms = Time.get_ticks_msec()
	phase = value
	changed.emit()
	_save()


static func phase_transition_expected(from: RunPhase, to: RunPhase) -> bool:
	return to in (RUN_PHASE_TRANSITIONS.get(from, []) as Array)


## El único lugar donde cambia `_stage`. `new_run`: empieza o se carga un run, la etapa del
## anterior no cuenta.
func _set_stage(value: RunStage, new_run: bool = false) -> void:
	if _stage == value:
		return
	if not new_run and not stage_transition_expected(_stage, value):
		_note_unexpected_transition("stage", RunStage.keys()[_stage], RunStage.keys()[value])
	_stage = value
	_dirty = true


static func stage_transition_expected(from: RunStage, to: RunStage) -> bool:
	return to in (RUN_STAGE_TRANSITIONS.get(from, []) as Array)


func stage() -> RunStage:
	return _stage


## Un cambio que no está en la tabla: se anota (Agent Log, o un warning sin sesión) y se aplica igual.
func _note_unexpected_transition(kind: String, from: String, to: String) -> void:
	unexpected_transitions += 1
	last_unexpected_transition = "oneshot %s: unexpected transition %s -> %s" % [kind, from, to]
	if controller != null and controller.agent_log != null:
		controller.agent_log.add(AgentLog.CH_STATE, last_unexpected_transition)
	else:
		push_warning(last_unexpected_transition)


func _add_activity(kind: String, text: String) -> void:
	var entry := {"time": _elapsed_text(), "kind": kind, "text": text}
	activity.append(entry)
	if activity.size() > ACTIVITY_LIMIT:
		activity.remove_at(0)
	activity_added.emit(entry)


## Milisegundos desde que empezó el run (para el contador de la tarea en curso).
func elapsed_ms() -> int:
	return _elapsed_ms()


func _elapsed_ms() -> int:
	return Time.get_ticks_msec() - _started_msec if _started_msec > 0 else 0


func _elapsed_text() -> String:
	var seconds := _elapsed_ms() / 1000
	return "%02d:%02d:%02d" % [seconds / 3600, (seconds / 60) % 60, seconds % 60]


func _task_name(index: int) -> String:
	var plan := current_plan()
	if index >= 0 and index < plan.size() and plan[index] is Dictionary:
		return str(plan[index].get("content", "task %d" % (index + 1)))
	return ""


## Avance real (D38): tareas completadas y checks que pasan. Un playtest o un resumen no cuentan.
func _progress() -> int:
	return _completed_count() + checks.filter(func(check: Dictionary) -> bool: return check.status == "pass").size()


func _completed_count() -> int:
	var count := 0
	for entry: Variant in current_plan():
		if entry is Dictionary and str(entry.get("status", "")) == "completed":
			count += 1
	return count


func _next_pending() -> int:
	var plan := current_plan()
	for i in plan.size():
		if plan[i] is Dictionary and str(plan[i].get("status", "")) != "completed":
			return i
	return -1


func _plan_pending() -> bool:
	return _next_pending() >= 0


## Primer párrafo del texto del turno, sin los bloques de código (el JSON de checks va aparte).
static func _summary_of(text: String) -> String:
	var fences := RegEx.create_from_string("(?s)```.*?(```|$)")
	for paragraph: String in fences.sub(text, "", true).split("\n\n", false):
		var line := paragraph.strip_edges()
		if not line.is_empty():
			return line.left(240)
	return ""


## Los comandos de shell pueden traer heredocs enteros: en la actividad va solo la primera línea.
static func _one_line(text: String) -> String:
	var line := text.strip_edges().get_slice("\n", 0)
	var cut := line.length() > ACTIVITY_LINE_CHARS or text.strip_edges().contains("\n")
	return (line.left(ACTIVITY_LINE_CHARS) + "…") if cut else line


static func _call_summary(call: ToolCall) -> String:
	var input: Variant = call.godot_arguments()
	if input is Dictionary:
		for key: String in ["scene", "path", "file_path", "node", "command"]:
			if input.has(key):
				return str(input[key]).get_file() if key in ["path", "file_path", "scene"] else str(input[key]).left(80)
	return call.status


static func _decode_image(data: String, mime_type: String) -> Image:
	if data.is_empty():
		return null
	var bytes := Marshalls.base64_to_raw(data)
	var image := Image.new()
	var error := ERR_FILE_UNRECOGNIZED
	match mime_type:
		"image/png":
			error = image.load_png_from_buffer(bytes)
		"image/jpeg", "image/jpg":
			error = image.load_jpg_from_buffer(bytes)
		"image/webp":
			error = image.load_webp_from_buffer(bytes)
	return image if error == OK and not image.is_empty() else null
