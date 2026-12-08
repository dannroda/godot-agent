# Constraints

Reglas de calidad del código de `addons/godot_agent/`. Las de la **parte A** las mide
`.github/scripts/health.py` en el CI (job **Code health**); las de la **parte B** se revisan al leer
el cambio. Sirven para humanos y para agentes: un agente que trabaja en este repo las lee antes de
escribir código. Complementan las reglas de código de [CONTRIBUTING.md](CONTRIBUTING.md#code), que
siguen valiendo (tipos estáticos, sin `class_name`, máquinas de estado D61, la UI no copia estado,
textos con `I18n.t`).

La auditoría que dio origen a estas reglas, con lo que hay que arreglar hoy:
[docs/revisiones/salud_2026-12-01.md](docs/revisiones/salud_2026-12-01.md).

## Cómo funciona el trinquete

Lo que ya estaba mal el 2026-12-01 está en `.github/health_baseline.json`. El check:

- **falla si algo es nuevo** (una función más larga que el límite, un símbolo muerto, un duplicado
  entre dos archivos que antes no se repetían, una dependencia de capa nueva);
- **falla si algo de la línea base creció** (un archivo gigante con una línea más, una función larga
  más larga, un anidamiento más profundo);
- **falla si algo de la línea base se arregló y la base no bajó**: el mismo commit que lo arregla
  corre `python3 .github/scripts/health.py --update`. Así la base solo baja, y subirla queda a la
  vista en el diff.

```sh
python3 .github/scripts/health.py --check    # lo que corre el CI
python3 .github/scripts/health.py --report   # todo lo que hay hoy, regla por regla
python3 .github/scripts/health.py --update   # reescribe la línea base (solo después de arreglar)
```

**Excepciones.** Si una regla no tiene sentido para un caso, no se esquiva: se explica en el mensaje
del commit por qué, y se corre `--update`. Un `--update` que **agrega** entradas sin esa explicación
no se acepta. Nunca se suben los límites de la parte A para que un cambio pase.

## A. Reglas medidas

| Regla | Límite | Por qué |
|---|---|---|
| `file-size` | Un `.gd` del addon tiene como mucho **1000 líneas**. Los 9 que hoy pasan ese límite no pueden crecer. | Un archivo que nadie puede leer entero junta responsabilidades que se rompen juntas. Lo nuevo va a un módulo nuevo, no al gigante. |
| `func-size` | Una función tiene como mucho **80 líneas**. | Por encima de eso mezcla trabajos y no se puede probar por partes. `send_prompt` (163 L, 47 ramas) es el ejemplo. |
| `nesting` | Como mucho **5 niveles** de indentación dentro de una función. | Con 6 a 8 niveles el caso borde que falla no se ve. Se aplana con `continue`/`return` tempranos o una función por caso. |
| `dead` | Toda `func`, `const`, `signal` o `var` del addon se nombra en algún otro lugar (addon, tests, escenas, `project.godot`). Las virtuales del motor y la interfaz de tools no cuentan. | El código que nadie llama igual hay que leerlo, migrarlo y mantenerlo compilando. Lo que no se usa se borra; si hace falta mañana, está en git. |
| `duplicate` | Dos archivos (o dos lugares de uno) no comparten **8 líneas de código iguales seguidas**. | Dos copias que tienen que cambiar juntas terminan distintas. Antes de copiar, se mueve a un helper y se llama de los dos lados. |
| `layers` | Un `preload` no cruza capas hacia arriba (tabla abajo). | Las flechas hacia arriba arman ciclos: un cambio en la UI rompe el dominio y el dominio no se puede probar sin la UI. |
| `process-wait` | Esperar un proceso externo con timeout se hace **solo** con `TurnChecks.run_process` (`core/turn_checks.gd`). | Había siete copias del mismo bucle. Una sola tiene un solo lugar donde arreglar el timeout, la gracia de stdout y el corte. |
| `dispatch` | Todo `_on_dock_action` tiene una rama `_:`. | Sin ella, un botón cuya acción ese host no conoce no hace nada y nadie se entera (pasó en la ventana aparte). |

### Capas

Son tres addons y ninguno hace `preload` (ni `load`, ni `extends`) de otro: `addons/godot_agent`
(el agente, ForgeAgent) y `addons/anvil_mcp` (el server MCP) solo usan su carpeta y `addons/forge_anvil_common`,
y la librería común solo se usa a sí misma (D63). Se hablan por `Engine.get_meta(&"anvil_mcp")`. La única
excepción es `addons/godot_agent/api/agent_tool.gd`, que extiende el de AnvilMcp para las tools de
proyecto viejas. `health.py` lo cuenta como `layers` y `test_addon_closure` lo prueba.

Dentro de cada addon, un archivo de la carpeta de la izquierda no hace `preload` de ninguna de la derecha:

| Carpeta | No puede depender de |
|---|---|
| `transport/` | todo lo demás del addon |
| `core/` | `session/`, `mcp/`, `oneshot/`, `ui/`, `completion/`, `acp/`, `editor/`, `review/`, `standalone/` |
| `config/` | `session/`, `mcp/`, `oneshot/`, `ui/`, `acp/`, `editor/`, `review/` |
| `acp/` | `session/`, `mcp/`, `oneshot/`, `ui/`, `editor/`, `review/` |
| `session/`, `mcp/`, `review/`, `editor/`, `oneshot/`, `playtest/` | `ui/`, `standalone/` |
| `completion/` | `ui/`, `session/`, `standalone/` |

Lo que todos necesitan (texto no confiable, git, rutas del proyecto, acceso al editor) vive en
`core/`. Para hablar hacia arriba: una señal o un `Callable` que el de arriba entrega.

## B. Reglas de revisión

No se pueden medir bien con un script; quien revisa el cambio (humano o agente) las mira.

1. **Un ciclo de vida es una máquina de estado explícita** (D61, CONTRIBUTING). Señales de que no
   lo es: dos o más `bool` que se prenden y se apagan en los mismos lugares (`_interrupt_for_queue` y
   `_send_after_reject`), un `bool` que repite algo que la fase ya dice (`_turn_running` al lado de
   `phase`), un `while flag: await process_frame` sin fecha límite, un "stale timeout" que destraba
   una bandera que alguien se olvidó de bajar. Si aparecen, va un `enum` de dos palabras con un solo
   setter y su tabla `_TRANSITIONS`.
2. **Toda espera tiene fecha límite.** Un `while ...: await` sin deadline cuelga el editor el día que
   el otro lado no contesta. La fecha límite y qué pasa al vencer van en el mismo lugar.
3. **Una acción que la UI compartida ofrece existe en todos los hosts que muestran esa UI** (el
   editor y la ventana aparte), o el host le dice al dock que no la ofrezca. Un botón que no hace
   nada es un bug, no un detalle.
4. **Antes de escribir un helper, buscar si ya existe.** Los de hoy: `TurnChecks.run_process`
   (procesos), `AtomicFile` (escrituras), `UntrustedText` (texto de afuera), `ProjectWriteGuard.is_inside`
   (rutas del proyecto), `AgentTheme.caption/badge/panel` y `ExtensionsUi.*` (widgets),
   `ProjectDirs.to_fs` (carpetas). Si hay dos parecidos, se usa uno y el otro se borra.
5. **Una regla de seguridad vive en un solo lugar.** Decidir si una ruta está dentro del proyecto,
   si un comando está permitido o si un texto es confiable se hace con la función que ya lo hace,
   nunca con una comparación de strings nueva.
6. **Nada "para después".** Sin opciones, parámetros, señales o variables que hoy no usa nadie
   (`_git_queue`, `release_game`). Sin interfaces con una sola implementación ni wrappers que solo
   pasan la llamada.
7. **Lo que se mueve conserva su manejo de errores y sus tests.** Partir un archivo gigante no
   cambia comportamiento; los tests de antes pasan sin tocarlos (salvo rutas de `preload`).
8. **Tests en las dos versiones.** Un arreglo se prueba en la estable más nueva y en la versión de
   desarrollo más nueva de Godot (hoy 4.7.2 y 4.8-rc1), y trae un test que falla sin el arreglo.

## Para un agente que trabaja acá

- Leé este archivo y la regla que toca tu cambio antes de escribir.
- Corré `python3 .github/scripts/health.py --check` antes de commitear. Si falla por algo nuevo tuyo,
  arreglalo; no corras `--update` para que pase.
- Si arreglaste algo de la línea base, corré `--update` y commiteá el JSON con el arreglo.
- Si una regla te parece mal para tu caso, decilo en la respuesta al usuario y en el commit; no la
  esquives en silencio.
