@tool
extends Resource
## Configuración por proyecto (D5): matriz de permisos y presupuestos de One-shot.
## Vive en res://addons/forge_agent/config/project_config.tres (excluido del export con el addon).

const ProjectDirs := preload("res://addons/anvil_mcp/common/core/project_dirs.gd")
const PATH := "res://addons/forge_agent/config/project_config.tres"
const ShellRules := preload("../session/shell_rules.gd")

## grupo (String) -> { modo (String) -> "allow" | "ask" | "deny" }. Vacío = defaults de la spec.
@export var permissions: Dictionary = {}
## Subagentes de Claude Code a la vez por modo (m7-43): mode_key -> int; 0 o ausente = sin límite.
@export var subagent_limits: Dictionary = {}
## Segundos que una tool MCP espera la respuesta de la UI en "ask" antes de denegar.
@export_range(10, 3600, 1, "suffix:s") var permission_timeout_s: int = 300
## Modo Auto (D57): reglas de shell `{pattern, list: "allow"|"ask", origin, added}`.
@export var auto_shell_rules: Array = ShellRules.default_rules()
@export_group("One-shot")
@export_range(1, 600, 1, "suffix:min") var budget_minutes: int = 45
@export_range(10000, 20000000, 1000) var budget_tokens: int = 1500000
@export_range(1, 100) var budget_playtests: int = 8
@export var checkpoints_enabled: bool = true
## Default del formulario: el agente escribe el spec y espera «Aprobar spec» antes de construir (D41).
@export var spec_review: bool = false
## Repeticiones iguales (check que falla, tool call que falla o cambio repetido) que el One-shot
## toma como loop (D38): la primera vez pide otro enfoque, la segunda pausa.
@export_range(2, 20) var loop_repeats: int = 3
## Vueltas de QA del One-shot (D55): cuántas veces evalúa un agente aparte, con una vuelta de
## corrección entre una y otra. 0 = sin evaluador (valen los checks que reporta el agente).
@export_range(0, 5) var qa_rounds: int = 2
## Criterios de evaluación del juego (D40): id -> {weight, threshold}. Vacío = defaults de
## oneshot/game_criteria.gd.
@export var criteria: Dictionary = {}
@export_group("Tools")
## Directorios fuera del proyecto que fs/* puede leer y escribir (rutas absolutas).
@export var extra_fs_roots: PackedStringArray = []
## MCP servers de terceros para el agente en este proyecto (m7-34): ver mcp/external_mcp_servers.gd.
## Los secretos van como $VARIABLE del entorno.
@export var mcp_servers: Array = []
## Carpeta de las tools propias del proyecto (m11-46): cada <nombre>.gd es godot.<nombre>.
@export var project_tools_dir: String = "res://agent_tools"
@export_range(1000, 200000, 1000) var max_output_chars: int = 20000
@export_range(256, 4096, 16, "suffix:px") var max_image_side: int = 1280
## Correr el autoload de playtest también en los runs manuales del usuario.
@export var playtest_on_manual_runs: bool = false
## tools/list compacto (D56): el núcleo tipado más godot.methods y godot.run para el resto, para
## que las descripciones de ~55 tools no ocupen contexto en cada turno. Vale desde la próxima sesión.
@export var compact_tools: bool = true
## Ejecución por código: tools/list trae solo godot.execute (el agente escribe GDScript restringido que
## llama a las tools) y godot.methods. Vale desde la próxima sesión.
@export var code_tools: bool = false
## Al terminar un turno de Construir o Auto, validar los scripts que cambiaron y devolverle los
## errores al agente (m11-04).
@export var verify_after_turn: bool = true
## Reglas por archivo del proyecto (m11-25): cuando el turno toca un archivo que coincide con una regla
## de .agents/rules, .claude/rules o .cursor/rules, mandarla en el próximo prompt a un agente que no la
## carga solo. Ver core/path_rules.gd.
@export var path_rules: bool = true
## Verificar jugando los criterios de un plan aprobado (m11-23): un playtest por criterio «WHEN …, THE
## GAME SHALL …», después de los checks del turno. La tarjeta del plan lo puede apagar para ese plan.
@export var verify_plan_criteria: bool = true
## Cuántos criterios juega una corrida como mucho; el resto queda para «Verificar el resto».
@export_range(1, 30) var verify_plan_criteria_max: int = 6
## Checks del proyecto al terminar un turno de Construir o Auto con cambios (m11-31): regresiones o
## comandos (ver core/turn_checks.gd). Un comando corre solo si se aprobó en esta máquina.
@export var turn_checks: Array = []
## Carpeta de las recetas del proyecto (m11-30): un .json por receta, versionable. Ver core/recipes.gd.
@export var recipes_dir: String = "res://agent_recipes"
## La carpeta de los modos del proyecto (m11-39): un .json por modo. Las mismas reglas que recipes_dir.
@export var modes_dir: String = "res://agent_modes"
## Hooks del proyecto en eventos del editor (m11-24): una escena o un script guardados, un juego que
## termina (ver core/project_hooks.gd). Un hook corre solo si se aprobó su definición en esta máquina.
@export var hooks: Array = []
## Guardar un snapshot de git del proyecto al empezar y al terminar cada turno de Construir o Auto,
## para ver qué cambió y volver atrás (m11-01). Sin git, no hace nada.
@export var turn_snapshots: bool = true
## Al cerrar una sesión en una copia aparte, ofrecer «Pushear y abrir un PR» (m11-10). Pushea la rama
## de la copia a origin: por eso viene apagado.
@export var github_pull_requests: bool = false
## Skills de Claude Code apagadas en este proyecto (m7-36), por su nombre (`plugin:skill` las de
## plugins). Vale desde la próxima sesión.
@export var disabled_skills: PackedStringArray = []
@export_group("Completion")
## Completado predictivo en este proyecto (además del on/off global del usuario, spec §16.10).
@export var completion_enabled: bool = true
## Prefijos (relativos a res://) que no entran al corpus de líneas del completado.
@export var completion_exclude: PackedStringArray = ["addons/"]


## Carga el recurso del proyecto o devuelve uno nuevo con los defaults (sin guardarlo).
static func load_or_default() -> Resource:
	var path := ProjectDirs.to_fs(PATH)  # fuera del editor, la del proyecto elegido (m20-13)
	if ResourceLoader.exists(path):
		var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if loaded and loaded.get_script() == load("res://addons/forge_agent/config/project_config.gd"):
			return loaded
	return new()


func save_to_project() -> Error:
	return ResourceSaver.save(self, ProjectDirs.to_fs(PATH))
