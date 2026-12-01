# Auditoría de Limpieza, Modularización y Simplificación

Fecha: 2026-11-25. Alcance: estado actual de `addons/godot_agent/` (78.438 líneas en 290 archivos `.gd`) y estructura del repositorio. Documento de solo análisis y planificación; no incluye cambios de código. Sigue a las revisiones previas (`patrones.md` y `arquitectura.md` del 2026-10-29).

---

## 1. Diagnóstico Ejecutivo

El código de `addons/godot_agent/` creció de **~38.000 líneas** (en `arquitectura.md`, 2026-10-29) a **78.438 líneas en 290 archivos `.gd`** — más del doble en un mes.

Aunque varias recomendaciones de `patrones.md` y `arquitectura.md` se implementaron bien (por ejemplo `AgentAdapter`, `PermissionBroker`, `Preauthorizations`, eliminación de llamadas privadas `dock.call(&"_...")`, cero `TODO/FIXME` y cero scripts huérfanos), la incorporación rápida de nuevas funcionalidades hizo que los scripts centrales crecieran más rápido que su descomposición:

| Script | Oct 2026 | Actual | Crecimiento | Funciones | Vars | Preloads |
|---|---:|---:|---:|---:|---:|---:|
| `addons/godot_agent/agent_plugin.gd` | 1.421 L | **3.179 L** | +124% | 153 | 59 | 113 |
| `addons/godot_agent/ui/dock/agent_dock.gd` | 1.513 L | **2.966 L** | +96% | 158 | 101 | 45 |
| `addons/godot_agent/session/session_controller.gd` | 1.585 L | **2.721 L** | +72% | 157 | 80 | 46 |
| `addons/godot_agent/oneshot/oneshot_run.gd` | 1.552 L | **2.242 L** | +44% | 125 | 84 | 24 |
| `addons/godot_agent/ui/main_screen/agent_main_screen.gd` | 1.352 L | **2.073 L** | +53% | 95 | 113 | 20 |
| `addons/godot_agent/mcp/tools/run_tools.gd` | — | **1.567 L** | nuevo gigante | 86 | 34 | 18 |
| `addons/godot_agent/ui/settings/settings_dialog.gd` | 1.118 L | **1.310 L** | +17% | 49 | 68 | 20 |
| `addons/godot_agent/ui/dock/composer.gd` | — | **1.220 L** | nuevo gigante | 78 | 48 | 5 |
| `addons/godot_agent/session/session_model.gd` | — | **1.137 L** | nuevo gigante | 83 | 39 | 6 |

**Indicadores globales de `addons/godot_agent/`:**
- **23,4% de todo el código** (18.415 líneas) vive en solo **9 archivos ≥ 1.000 líneas**.
- Distribución de tamaño: **9** archivos ≥ 1.000 L · **18** de 500–999 L · **56** de 300–499 L · **120** de 100–299 L · **87** < 100 L.
- Complejidad interna: **37 funciones ≥ 80 líneas** (5 de ellas ≥ 150 líneas) y **22 funciones con ≥ 6 niveles de indentación**.
- Distribución por carpeta: `ui/` (21.410 L, 65 archivos), `mcp/` (13.482 L, 43), `session/` (10.604 L, 43), `core/` (8.599 L, 39), `playtest/` (5.373 L, 28), `completion/` (4.676 L, 23), `oneshot/` (3.399 L, 8).

---

## 2. Lo que NO debe tocarse (Decisiones Intencionales)

Antes de refactorizar, conviene preservar explícitamente las decisiones de diseño que cumplen un propósito deliberado (*Chesterton's Fence*):

1. **Separación `plugin.gd` (50 L) → `agent_plugin.gd` vía `load()`:** optimización intencional (`m16-15`) para evitar que Godot recompile todo el grafo de scripts al habilitar el plugin. Debe mantenerse ese punto de entrada delgado.
2. **Cero declaraciones `class_name` en todo el addon:** decisión deliberada (validada por `tests/fixtures/global_names/`) para no contaminar el espacio global de clases de los proyectos donde se instala el addon. Toda extracción de módulos nuevos debe seguir usando `preload(...)` en constantes locales.
3. **Dominio basado en `RefCounted`:** la mayoría de las capas de negocio no heredan de `Node` y se prueban sin escena. Los nuevos módulos extraídos deben preservar este enfoque.
4. **Límites de memoria y escrituras atómicas:** `AtomicFile`, topes de conversación/logs y chequeos `is_inside_tree()` tras `await` en el dock ya están resueltos (`patrones.md`) y deben mantenerse intactos al mover código.

---

## 3. Pilar 1 — Modularización de Scripts Gigantes

### 3.1 `addons/godot_agent/agent_plugin.gd` (3.179 L · 153 funcs · 113 preloads)

Aunque su comentario inicial lo describe como *"Raíz de composición del addon"*, hoy concentra **al menos 8 responsabilidades de coordinación en tiempo de ejecución** además del cableado inicial (`_enter_tree` de 247 L y `_exit_tree` de 137 L).

| Bloque aproximado | Responsabilidad actual | Módulo sugerido |
|---|---|---|
| L1149–L1442 | Arranque de `McpServer`, registro de las ~25 familias de tools (`_start_mcp_server` de 158 L), servidores MCP externos, recarga de project tools | `mcp/mcp_bootstrap.gd` |
| L2190–L2657 | Creación/cierre/renombrado de pestañas de sesión, worktrees/copias (`_ask_copy_fate`, `_resolve_copy`), handoff y foco entre pestañas | `session/session_tab_coordinator.gd` |
| L1775–L2099 | Reinicio del editor, supervisor, reapertura de pestañas/variantes y restauración de One-shot | `editor/restart_coordinator.gd` |
| L662–L746 | Hooks al guardar/escribir (`_on_saved_for_hooks`, `_on_hook_held`, `_run_hook_action`) | `editor/hooks_coordinator.gd` |
| L1530–L1612 | Chequeo e instalación de actualizaciones del addon | `core/update_coordinator.gd` |
| L2658–L2755 | Segunda opinión (`_oracle`, `_turn_diff`, `_second_opinion_for_user`) y reporte diagnóstico | `session/second_opinion_coordinator.gd` |
| L869–L1099 | Despacho de acciones del dock (`_on_dock_action`, 120 L) y regresiones | Delegar acciones mediante señales tipadas o handlers por dominio |

**Meta:** reducir `agent_plugin.gd` a < 500 líneas dedicadas exclusivamente a instanciar servicios/coordinadores, cablear señales y desarmarlos en `_exit_tree`.

---

### 3.2 `addons/godot_agent/ui/dock/agent_dock.gd` (2.966 L · 158 funcs · 101 vars)

El propio archivo ya tiene marcadores `# ---` que reflejan ~8 vistas/controladores pegados en un único script (`_ready` de 189 L, `_build_header` de 112 L):

| Sección actual | Líneas | Extracción sugerida |
|---|---:|---|
| Header y modos (`# --- header y modos`) | L532–L922 | `ui/dock/dock_header_bar.gd` (selector de agente/modelo/modo/cuentas) |
| Cuota del plan (`# --- cuota del plan`) | L923–L1018 | `ui/dock/quota_banner.gd` |
| Revisión (`# --- revisión`) | L1019–L1555 | Mover coordinación de acciones/PR/findings hacia `ui/dock/review_panel.gd` o `ui/dock/review_controller.gd` |
| Cola de prompts (`# --- cola de prompts`) | L1890–L2253 | Consolidar en `ui/dock/prompt_queue_view.gd` |
| Contexto del prompt (`# --- contexto del prompt`) | L2254–L2511 | `ui/dock/context_chips_controller.gd` (chips, `@` menciones, capturas, pick point) |
| Presets de export (`# --- presets de export`) | L2512–L2564 | `ui/dock/export_preset_banner.gd` |
| Traspaso / Handoff (`# --- traspaso`) | L2565–L2769 | `ui/dock/handoff_banner.gd` |
| `/remember` y recetas (`# --- /remember`, `# --- recetas`) | L2770–L2966 | `ui/dock/dock_slash_commands.gd` (o `recipe_launcher.gd` + `remember_command.gd`) |

---

### 3.3 `addons/godot_agent/session/session_controller.gd` (2.721 L · 157 funcs · 80 vars)

Ya se extrajeron `PermissionBroker` y `UsageQuery`, pero se sumaron reglas por archivo, verificación de criterios, ejecución de recetas, planes de bloque y login ACP:

| Subsistema mezclado | Líneas | Extracción sugerida |
|---|---:|---|
| Reglas por archivo (`path_rules`) | L883–L967 | `session/path_rules_tracker.gd` |
| Verificación post-turno y checks (`_verify_turn`, `_run_turn_checks`) | L982–L1075, L1481–L1518 | `session/turn_verifier.gd` |
| Recetas y bucle de playtest de recetas | L1076–L1218 | `session/recipe_run_controller.gd` |
| Verificación de criterios del plan | L1229–L1480 | `session/criteria_verifier.gd` |
| Flujo de autenticación/login ACP | L1903–L2025 | `session/auth_flow.gd` |
| Ciclo de vida de sesiones (`_open_session`, `_load_session`, `list`, `close`, `delete`) | L495–L593, L2301–L2390 | `session/session_lifecycle.gd` |
| Aprobación de plan y progreso de plan | L2452–L2613 | `session/plan_approval_flow.gd` |

Además, `send_prompt()` (L646–L802, 157 L) coordina envío, etiquetas, reglas de ruta, snapshots, verificación y cuota en una sola función; al extraer los colaboradores anteriores, queda como un pipeline lineal corto.

---

### 3.4 `addons/godot_agent/oneshot/oneshot_run.gd` (2.242 L · 125 funcs · 84 vars)

Sus encabezados marcan límites limpios para partirlo en 4 piezas:
- **Evaluador QA (`# --- evaluador`, L1574–L1889)** → `oneshot/oneshot_evaluator.gd`.
- **Persistencia (`# --- persistencia`, L1890–L2077)** → `oneshot/oneshot_serializer.gd` (`to_dict`, `_apply`, restauración de estado/etapa).
- **Presupuestos y cuota (`# --- presupuestos y cuota`, L1439–L1573)** → `oneshot/oneshot_budget.gd`.
- **Orquestador central (`oneshot_run.gd`)**: enfocado en transiciones de fase/etapa y coordinación de turnos.

---

### 3.5 Otros Scripts ≥ 1.000 Líneas y Segundo Nivel

| Archivo | Líneas | Problema principal | División sugerida |
|---|---:|---|---|
| `ui/main_screen/agent_main_screen.gd` | 2.073 L | 113 variables de UI; mezcla formulario inicial (`_build_form` 167 L), vista de ejecución, selector de tablero Scope Compass (L1610–L1774) y diálogos (`_build_dialogs` 121 L) | `oneshot_form_view.gd`, `oneshot_run_view.gd`, `board_picker_controller.gd`, `oneshot_dialogs.gd` |
| `mcp/tools/run_tools.gd` | 1.567 L | 66 `await`s; mezcla control del proceso/debugger, normalización de pasos de input (L951–L1105), tools de inspección (L1216–L1344) y runner de regresiones (L1345–L1451) | `playtest/input_step_normalizer.gd`, `mcp/tools/game_inspect_tools.gd`, `mcp/tools/regression_tools.gd` |
| `ui/settings/settings_dialog.gd` | 1.310 L | Construye en línea las secciones de agentes, perfiles y carga/guardado, pese a tener páginas separadas para otras secciones | Extraer `agents_settings_page.gd` y `general_settings_page.gd` |
| `ui/dock/composer.gd` | 1.220 L | Mezcla entrada de texto, auto-redimensionado, adjuntos (L756–L842), historial de prompts (L843+) y menús emergentes | Extraer `composer_attachments.gd` y `prompt_history_store.gd` |
| `session/session_model.gd` | 1.137 L | 24 señales; mezcla el estado observable con el reducer de eventos `session/update` (L709+) | Extraer `session/session_update_reducer.gd` |

**Segundo nivel a vigilar (800–904 L):**
- `core/scene_revert.gd` (904 L): separar parser de secciones `.tscn` (`tscn_document.gd`) de la lógica de revert.
- `ui/extensions/extensions_window.gd` (864 L): separar cada pestaña (skills, comandos, instrucciones) del diálogo contenedor.
- `playtest/runtime/playtest_probe.gd` (838 L): separar despacho de comandos de inspección de la inyección de inputs (`L603+`).
- `mcp/tools/scene_edit_tools.gd` (810 L): separar edición de nodos/propiedades de gestión de instancias/conexiones.

---

## 4. Pilar 2 — Limpieza de Capas y Dependencias Circulares

El análisis de los `preload(...)` entre subcarpetas de `addons/godot_agent/` muestra dependencias circulares y fugas de capas:

```mermaid
flowchart LR
    core["core/ (base)"]
    transport["transport/"]
    acp["acp/"]
    config["config/"]
    session["session/"]
    oneshot["oneshot/"]
    mcp["mcp/"]
    review["review/"]
    editor["editor/"]
    ui["ui/"]

    session --> core
    session --> acp
    session --> config
    session --> oneshot
    session --> mcp
    mcp --> session
    mcp --> ui
    review --> ui
    editor --> ui
    ui --> editor

    core -. "ciclo / fuga" .-> mcp
    core -. "ciclo / fuga" .-> oneshot
    core -. "ciclo / fuga" .-> session
    core -. "ciclo / fuga" .-> transport
    acp -. "ciclo" .-> session
    config -. "ciclo" .-> session
```

### Violaciones concretas

| Tipo | Origen → Destino | Archivos exactos | Solución recomendada |
|---|---|---|---|
| **Fuga en `core/`** | `core` → `mcp/untrusted_text.gd` | `core/pr_watch.gd:9`, `core/project_hooks.gd:27`, `core/github_reviews.gd:9` | Mover `untrusted_text.gd` (utilidad transversal de sanitización) a `core/` |
| **Fuga en `core/`** | `core` → `oneshot/git_checkpoints.gd` | `core/pr_watch.gd:8`, `core/github_reviews.gd:8` (también `session/turn_snapshots.gd:10`, `session/worktree_session.gd:8`) | Mover `git_checkpoints.gd` a `core/` |
| **Ciclo `core <-> session/mcp/completion`** | `core` → `session`, `mcp`, `completion` | `core/diagnostic_report.gd:10`, `core/harness_settings.gd:9-10` | Mover `diagnostic_report.gd` a capa superior (o pasar datos planos) y desacoplar modelos de configuración en `config/` |
| **Ciclo `acp <-> session`** | `acp` → `session` | `acp/fs_handler.gd:13` → `session/project_write_guard.gd` | Mover `project_write_guard.gd` a `core/` o inyectar un `Callable` validador en `FsHandler` |
| **Ciclo `config <-> session`** | `config` → `session` | `config/project_config.gd:7` → `session/shell_rules.gd` | Mover `shell_rules.gd` a `core/` o `config/` |
| **Dominio/MCP → `ui/`** | `mcp`, `review`, `editor` → `ui/editor_context.gd` | `mcp/tool_registry.gd:17`, `mcp/tools/diagnostic_tools.gd:15`, `review/review_annotations.gd:15`, `editor/editor_sync.gd:23`, `editor/agent_follower.gd:10` | Mover `editor_context.gd` a `editor/` (no es UI, es acceso al estado del editor) |
| **Ciclo `ui <-> editor`** | `ui` → `editor` | `ui/dock/session_tabs.gd:24` → `editor/desktop_notifier.gd` | Inyectar el notificador o emitir señal desde `session_tabs.gd` |
| **`EditorInterface` en dominio** | Acceso directo al singleton del editor | `core/asset_store.gd` (6 usos), `completion/completion_service.gd` (7), `review/review_annotations.gd` (3), `session/session_coordinator.gd` (1) | Inyectar adaptador/callback desde el plugin (pendiente desde A6 en `arquitectura.md`) |

---

## 5. Pilar 3 — Simplificación de Código

### 5.1 Funciones con Mayor Complejidad y Anidamiento

Hay **22 funciones con ≥ 6 niveles de indentación** y **37 funciones ≥ 80 líneas**. Prioritarias:

| Archivo y línea | Función | Métrica | Simplificación concreta |
|---|---|---|---|
| `ui/dock/entries/elicitation_view.gd:66` | `_build_fields()` | **147 L · 8 niveles** | Extraer constructor por tipo de campo (`_build_enum_field`, `_build_bool_field`, etc.) |
| `session/session_digest.gd:42` | `facts()` | **39 L · 8 niveles** | Aplanar con `continue` tempranos y predicado de filtrado |
| `ui/dock/entries/tool_group_view.gd:251` | `_refresh_extra()` | **70 L · 7 niveles** | Separar renderizado por tipo de salida/adjunto |
| `mcp/tools/value_coercion.gd:34` | `convert_value()` | **116 L · 6 niveles** | Separar conversión por familia de tipos |
| `mcp/tools/run_tools.gd:951` | `normalize_steps()` | **112 L · 6 niveles** | Extraer normalizador por tipo de paso en módulo propio |
| `ui/dock/entries/plan_approval_view.gd:42` | `_build()` | **139 L · 3 niveles** | Separar cabecera, lista de pasos y barra de acciones |
| `session/permission_broker.gd:162` | `on_request_permission()` | **127 L · 3 niveles** | Separar resolución automática de la ruta interactiva |

### 5.2 Acoplamiento de Árbol de Escena en UI (`get_parent()`)

Se detectaron **53 usos de `get_parent()`**, varios en `ui/` manipulando hermanos o contenedores padre por posición:
- `ui/dock/agent_dock.gd:569-570, 600` (`_history_button.get_parent()`, `_settings_button.get_parent()`)
- `ui/dock/composer.gd:488-489` (`_meter.get_parent()`)
- `ui/main_screen/agent_main_screen.gd:934, 953, 983, 1355, 1640`

**Simplificación:** guardar referencia directa al contenedor o declararlo en la escena `.tscn`.

### 5.3 Duplicación y Boilerplate Repetitivo

1. **Funciones duplicadas exactas:**
   - `_status_bar()` en `review/review_annotations.gd:157` y `editor/turn_change_marks.gd:165` → mover a helper compartido de `editor/`.
   - `_remove_tree()` en `core/addon_updater.gd:212` y `core/native_install.gd:681` → mover a `core/fs_utils.gd` o `core/atomic_file.gd`.
2. **Boilerplate en `ui/`:** `_hint()` repetido en 6 scripts de `ui/settings/` junto con `_heading`, `_muted_label`, `_accent_button` → crear `ui/ui_kit.gd` con constructores estáticos livianos.
3. **Boilerplate en `mcp/tools/`:** 23 módulos repiten helpers internos `_done()` / `_fail()` → unificar constructores de respuesta en `mcp/mcp_tool.gd`.

---

## 6. Pilar 4 — Limpieza de Repositorio e Higiene

1. **16 archivos de capturas sueltos en la raíz del proyecto** (sin rastrear): `x_accounts*.png`, `x_copy.png`, `x_rename.png`, `x_second.png`, `x_two_tabs.png`, `x_waiting.png` y sus `.import`.
2. **Archivos sin rastrear ambiguos:** `addons/godot_agent/config/project_config.tres`, `skills/` y `tests/fixtures/models/triangle.glb.import` (definir si se versionan o se agregan a `.gitignore`).
3. **Carpeta `tests/tmp/`:** 43 archivos residuales de ejecuciones previas (ignorada en `.gitignore`, conviene vaciarla).
4. **Carpeta `tests/upstream/`:** mezcla reportes de bugs del motor (`issue_*.md`, `proposal_*.md`, `main_screen_orphan.zip`) dentro de `tests/`. Conviene moverlos a `docs/upstream/` si no forman parte de la suite automática.
5. **Llamadas `print()` en `addons/godot_agent/` (24 ocurrencias):** revisar las de `extension_tests.gd` (3) y `editor_supervisor.gd` (1) (las de `regression_cli.gd` y `mcp_stdio_shim.gd` son salidas de CLI esperadas).

---

## 7. Hoja de Ruta Recomendada (4 Fases Incrementales)

1. **Fase 1 — Higiene y duplicación inmediata (bajo riesgo):**
   - Limpiar capturas `x_*.png` + `.import`, definir estado de `project_config.tres`/`skills/` y vaciar `tests/tmp/`.
   - Unificar `_status_bar()` y `_remove_tree()`, e introducir `ui/ui_kit.gd`.
2. **Fase 2 — Sanear arquitectura de capas:**
   - Mover `untrusted_text.gd`, `git_checkpoints.gd`, `project_write_guard.gd` y `shell_rules.gd` a `core/` (o capa base) para eliminar ciclos.
   - Mover `ui/editor_context.gd` a `editor/editor_context.gd`.
   - Inyectar `EditorInterface` en `core/asset_store.gd` y `completion/completion_service.gd`.
3. **Fase 3 — Descomponer los 4 scripts más críticos (con tests en verde tras cada extracción):**
   - `session/session_controller.gd` → `agent_plugin.gd` → `oneshot/oneshot_run.gd` → `ui/dock/agent_dock.gd`.
4. **Fase 4 — Segundo bloque de modularización y simplificación fina:**
   - Dividir `agent_main_screen.gd`, `run_tools.gd`, `settings_dialog.gd`, `composer.gd` y `session_model.gd`.
   - Aplanar las funciones con ≥ 6 niveles de indentación y eliminar `get_parent()` en UI.
