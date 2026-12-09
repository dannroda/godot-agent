@tool
extends RefCounted
## El plan que presenta un agente con modo plan para que se apruebe (m11-22): en Claude Code es el
## request_permission de ExitPlanMode (kind switch_mode, el plan en rawInput.plan; ver
## tests/fixtures/acp/exit_plan_mode_0105.json). La tarjeta ofrece aprobar (pasa a Construir),
## editarlo o seguir planeando con un motivo; lo editado y el motivo vuelven al agente como prompt
## del harness cuando termina el turno que cortó el rechazo.

const LineDiff := preload("../core/line_diff.gd")
const PermissionRequest := preload("permission_request.gd")
const I18n := preload("res://addons/forge_anvil_common/core/i18n.gd")

const TOOL_NAME := "ExitPlanMode"
const KIND_SWITCH_MODE := "switch_mode"
## La opción de 0.105 que aprueba sin cambiar a auto ni bypass: las ediciones siguen pidiendo permiso.
const DEFAULT_OPTION_ID := "exit-plan-default"
## m11-58: un agente sin modo plan presenta el plan en un bloque cercado con este lenguaje.
const BLOCK_LANGUAGE := "plan"
const BLOCK_APPROVE_ID := "approve-plan"
const BLOCK_REJECT_ID := "keep-planning"
## Cómo se le pide al agente que vuelva a presentar el plan.
const PRESENT_TOOL := "present it again for approval (ExitPlanMode)"
const PRESENT_BLOCK := "present it again for approval in a ```plan block at the end of your answer"


## true si el pedido es un plan a aprobar: la tool ExitPlanMode (por `name`, el `_meta` de Claude
## Code o el ToolCall ya conocido) o un switch_mode que trae el plan.
static func is_plan_request(tool_call: Dictionary, known_tool_name: String = "") -> bool:
	if not plan_text(tool_call).is_empty() and str(tool_call.get("kind", "")) == KIND_SWITCH_MODE:
		return true
	return TOOL_NAME in [str(tool_call.get("name", "")), known_tool_name, _meta_tool_name(tool_call)]


## El texto del plan: rawInput.plan o, si no, el primer bloque de texto del contenido.
static func plan_text(tool_call: Dictionary) -> String:
	var input: Variant = tool_call.get("rawInput")
	if input is Dictionary and input.get("plan") is String and not str(input.plan).strip_edges().is_empty():
		return str(input.plan)
	var content: Variant = tool_call.get("content")
	if content is Array:
		for block: Variant in content:
			if block is Dictionary and block.get("content") is Dictionary and block.content.get("type") == "text":
				var text := str(block.content.get("text", ""))
				if not text.strip_edges().is_empty():
					return text
	return ""


## Solo «aprobar» (la de 0.105, o la primera allow_once) y «rechazar» (reject_once): las de auto,
## bypass y «clear context» se saltean la matriz de Construir o arrancan otra query en el mismo turno.
static func filter_options(options: Array) -> Array:
	var allow: Variant = null
	var reject: Variant = null
	for option: Variant in options:
		if not option is Dictionary:
			continue
		if str(option.get("optionId", "")) == DEFAULT_OPTION_ID:
			allow = option
	for option: Variant in options:
		if not option is Dictionary:
			continue
		var kind := str(option.get("kind", ""))
		if allow == null and kind == "allow_once":
			allow = option
		if reject == null and kind == "reject_once":
			reject = option
	if reject == null:
		for option: Variant in options:
			if option is Dictionary and str(option.get("kind", "")) == "reject_always":
				reject = option
				break
	var result: Array = []
	if allow != null:
		result.append(allow)
	if reject != null:
		result.append(reject)
	return result


## Lo que se le manda al agente con el plan editado: el diff de líneas y el plan entero.
static func edit_feedback(original: String, edited: String, in_block: bool = false) -> String:
	var lines: PackedStringArray = []
	for op: Dictionary in LineDiff.diff(original, edited):
		match op.kind:
			LineDiff.ADD:
				lines.append("+ " + str(op.text))
			LineDiff.REMOVE:
				lines.append("- " + str(op.text))
	return ("I edited your plan instead of approving it. Rework the plan with my changes and %s; don't start implementing yet.\n\n"
		+ "Changed lines (- removed, + added):\n```diff\n%s\n```\n\nThe plan as I left it:\n\n%s") % [_present(in_block), "\n".join(lines), edited.strip_edges()]


## «Seguir planeando» con un motivo.
static func keep_planning_feedback(reason: String, in_block: bool = false) -> String:
	return "I didn't approve your plan. Keep planning and %s; don't start implementing yet. What to change: %s" % [_present(in_block), reason.strip_edges()]


static func _present(in_block: bool) -> String:
	return PRESENT_BLOCK if in_block else PRESENT_TOOL


## «Planificar» / `/plan` (m11-58): el pedido del plan. Con modo plan propio (Claude Code) el agente
## lo presenta con su herramienta y sale la tarjeta de ExitPlanMode; sin él, lo deja en un bloque
## ```plan al final de la respuesta, que el harness convierte en la misma tarjeta.
static func request_prompt(what: String, agent_has_plan_mode: bool) -> String:
	var how := ("When it's ready, present it for my approval with your plan tool (ExitPlanMode)." if agent_has_plan_mode
		else "When it's ready, end your answer with the whole plan, in Markdown, inside a single fenced block whose language is `plan` (```plan … ```). Write nothing after that block; I approve or edit the plan from there.")
	return ("Plan this before building it, and don't change any file yet: %s\n\n"
		+ "Read what you need from the project first. Start the plan with a `# Plan: <short title>` heading; then it should have:\n"
		+ "1. What has to happen in the game, as playable criteria (\"WHEN the player touches an enemy, THE GAME SHALL take one life away\").\n"
		+ "2. The design in Godot terms: new or changed scenes and nodes, scripts, signals, autoloads, input map actions and collision layers.\n"
		+ "3. Numbered tasks, small enough to check one by one.\n\n%s") % [what.strip_edges(), how]


## Lo que se manda al aprobar un plan presentado en bloque: construirlo en Construir, con las tareas
## como lista del agente (así plan_view las tilda).
static func approved_prompt(plan_path: String) -> String:
	var saved := (" It's saved in `%s`." % plan_path) if not plan_path.is_empty() else ""
	return ("I approved your plan.%s Implement it now, following its numbered tasks in order; keep them as your plan/todo list and mark each one as you finish it. "
		+ "If something in the plan turns out to be wrong, tell me before changing course.") % saved


## El plan que el agente dejó en `text`: su último bloque ```plan o, si no, el archivo de plan que enlaza.
static func presented_plan(text: String) -> String:
	var plan := plan_block(text)
	return plan if not plan.is_empty() else linked_plan(text)


## Antigravity (`agy acp`) en su modo plan escribe el plan en un archivo y lo enlaza en vez de un bloque:
## «[implementation_plan.md](file:///…/brain/<sesión>/implementation_plan.md)». El texto de ese archivo
## (un link `file://` a un `…plan.md`), o "" si no hay link o no se lee.
static func linked_plan(text: String) -> String:
	var found := RegEx.create_from_string("\\(file://(/[^)\\s]*plan\\.md)\\)").search(text)
	if found == null:
		return ""
	var path := found.get_string(1).uri_decode()
	if RegEx.create_from_string("^/[A-Za-z]:/").search(path):
		path = path.substr(1)  # file:///C:/… en Windows
	return FileAccess.get_file_as_string(path).strip_edges() if FileAccess.file_exists(path) else ""


## El plan del último bloque ```plan de `text` ("" si no hay). Un bloque sin cerrar no cuenta: el
## agente pudo cortarse a mitad del plan.
static func plan_block(text: String) -> String:
	var regex := RegEx.create_from_string("(?ms)^[ \\t]*```" + BLOCK_LANGUAGE + "[ \\t]*\\r?\\n(.*?)\\r?\\n[ \\t]*```[ \\t]*\\r?$")
	var found: Array[RegExMatch] = regex.search_all(text)
	if found.is_empty():
		return ""
	return found[-1].get_string(1).strip_edges()


## Los criterios jugables de un plan (m11-23), en orden: los renglones «WHEN|WHILE|IF … SHALL …» (o
## «CUANDO|MIENTRAS|SI … DEBE …»), con o sin viñeta o número, sin negritas ni comillas. Un criterio que
## sigue en el renglón de abajo (sin viñeta nueva) se une.
static func criteria(plan: String) -> PackedStringArray:
	var items: PackedStringArray = []
	var bullet := RegEx.create_from_string("^\\s*(?:[-*+]|\\d+[.)])\\s+")
	for raw: String in plan.replace("\r\n", "\n").split("\n"):
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#") or line.begins_with("```"):
			items.append("")
			continue
		if bullet.search(raw) or items.is_empty() or items[-1].is_empty():
			items.append(bullet.sub(raw, "").strip_edges())
		else:
			items[-1] += " " + line
	var criterion := RegEx.create_from_string("(?i)^(?:WHEN|WHILE|IF|WHERE|CUANDO|MIENTRAS|SI)\\b.*\\b(?:SHALL|DEBE|DEBER[ÁA])\\b")
	var result: PackedStringArray = []
	for item: String in items:
		var clean := item.replace("**", "").replace("__", "").strip_edges()
		for quote: String in ["\"", "“", "«"]:
			clean = clean.trim_prefix(quote)
		for quote: String in ["\"", "”", "»"]:
			clean = clean.trim_suffix(quote)
		clean = clean.strip_edges()
		if criterion.search(clean) and not clean in result:
			result.append(clean)
	return result


## El título de un plan (`# Plan: <título>`); "" si no lo tiene.
static func plan_title(plan: String) -> String:
	var found := RegEx.create_from_string("(?m)^#\\s*Plan:\\s*(.+?)\\s*$").search(plan)
	return found.get_string(1) if found else ""


## La tarjeta para un plan presentado en bloque: el mismo PermissionRequest que la de ExitPlanMode,
## pero propio del harness (no hay pedido ACP que contestar).
static func block_request(plan: String) -> PermissionRequest:
	var request := PermissionRequest.new()
	request.title = I18n.t("Plan ready to build")
	request.group = "other"
	request.plan_text = plan
	request.from_block = true
	request.options = [
		{"optionId": BLOCK_APPROVE_ID, "name": "Approve and build", "kind": PermissionRequest.KIND_ALLOW_ONCE},
		{"optionId": BLOCK_REJECT_ID, "name": "Keep planning", "kind": PermissionRequest.KIND_REJECT_ONCE},
	]
	return request


## «Denegar con motivo» en cualquier tarjeta de permiso: el adapter solo le manda al agente que se
## rechazó; el motivo sale después como prompt.
static func deny_feedback(title: String, reason: String) -> String:
	return "I denied «%s». Reason: %s" % [title.strip_edges(), reason.strip_edges()]


## +N −M entre dos versiones del plan (para el contador del editor y el resultado de la tarjeta).
static func change_counts(original: String, edited: String) -> Dictionary:
	return LineDiff.count(LineDiff.diff(original, edited))


static func _meta_tool_name(tool_call: Dictionary) -> String:
	var meta: Variant = tool_call.get("_meta")
	if meta is Dictionary and meta.get("claudeCode") is Dictionary:
		return str(meta.claudeCode.get("toolName", ""))
	return ""
