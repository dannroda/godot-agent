# One-shot

[Inicio](Inicio.md) · [English](../en/One-shot.md)

![La pantalla One-shot con un run en curso: el plan con una tarea hecha y otra en marcha, los presupuestos, la actividad, el último playtest, las verificaciones y los checkpoints](https://raw.githubusercontent.com/dannroda/godot-agent/main/docs/images/es/oneshot.png)

El One-shot le da al agente un objetivo entero ("Pong de 2 jugadores con puntaje", "un shooter top-down con tres tipos de enemigos") y lo deja trabajar solo. El harness lo mantiene en carril con:

- un plan y un spec;
- presupuestos;
- checkpoints git a los que podés volver;
- playtests con capturas;
- verificaciones que tiene que reportar.

## Arrancar un run

1. Elegí **One-shot** en el dock: se abre la pantalla **One-shot**.
2. Escribí el objetivo. El editor crece con la pantalla, así que entran objetivos largos.
   - **+ Archivos de referencia…** suma archivos para que el agente siga: un documento de diseño (GDD), arte conceptual, un boceto de nivel… También podés soltarlos en el formulario desde el FileSystem. El agente los lee antes de escribir el spec y el evaluador de QA compara el juego con ellos; donde no coinciden con el objetivo, gana el objetivo. Los del proyecto se leen donde están; el resto se copia a la carpeta del run (`refs/`, hasta 50 MB cada uno).
   - **Desde el tablero…** (en un proyecto organizado con [Scope Compass](Settings.md#scope-compass)) arranca desde una tarea o un hito del tablero: elegí uno de los abiertos (escribí para filtrar) y su título y descripción pasan a ser el objetivo, que podés seguir editando. El agente la lee con sus pasos, decisiones y documentos referenciados antes de escribir el spec, la pasa a doing, suma su plan como pasos de la tarea y los tilda mientras avanza, le vincula el spec y al terminar completa su test y sus notas y la pasa a revisión. Con un hito hace eso con cada tarea abierta que trabaja. Si la tarea tiene una etiqueta `agente:<nombre>` (o `agent:`) o un assignee, elige el agente del run: un nombre que coincide con tus agentes (el agente, su familia como `claude` o `codex`, la cuenta o su email, como en `agente:codex trabajo`) lo selecciona a la derecha, donde lo podés seguir cambiando; uno que no coincide con ninguno deja el agente como estaba y lo dice debajo del chip. Con **Otros agentes para el spec y el QA**, el agente del spec solo lee la tarea y el constructor la lleva al día. La ✕ del chip la quita.
3. Revisá los presupuestos (tiempo, tokens, playtests) y las opciones:
   - **Crear un checkpoint git antes de cada tarea de One-shot**: un commit por tarea en una rama del agente;
   - **Revisar el spec antes de construir**: el agente escribe primero el spec y te espera.
   - **Modo del proyecto del constructor** (si el proyecto tiene [modos del proyecto](Modos-y-permisos.md#modos-del-proyecto)): el constructor solo escribe los archivos de ese modo y sigue sus instrucciones; el evaluador y QA trabajan como siempre. Lo que el modo haría preguntar (comandos de shell, tools del proyecto, otros servidores MCP) se deniega, porque en un run nadie contesta tarjetas, y una línea bajo el selector lo avisa. Verificar el juego (correr escenas, playtests, capturas) sigue andando.
4. Arrancá. Si hay cambios sin commitear, el harness pregunta antes; esos cambios quedan en un commit "WIP" en la rama del agente, nunca en la tuya.

Nunca corras un One-shot sobre un repo donde no quieras ramas nuevas. Para probarlo, `tests/make_sandbox.sh <carpeta>` arma un proyecto descartable.

## Cómo avanza un run

1. **Spec**: el agente escribe `spec.md`, una descripción de alto nivel del juego: mecánicas, loop de juego, dirección visual y qué es "terminado". Con **Revisar el spec antes de construir**, el run espera en "Spec para revisar": la columna del plan muestra el spec, **Editar** lo abre y **Aprobar spec** arranca la construcción. Para cambiarlo también podés decirle al agente en el chat qué querés: aplica el cambio al spec, sin construir nada, y vuelve a esperar tu aprobación.
2. **Plan**: el agente convierte el spec en tareas. Podés editar el plan mientras corre; el agente lo relee al terminar el turno. Cada tarea muestra cuánto tardó, y la que está en curso cuenta en vivo.
3. **Construir y verificar**: en cada tarea, el agente edita, corre el juego (`run_scene`), mira frames (`capture_game_frame`), lee errores y reporta **verificaciones** (`pass`, `fail`, `pending`). Mantiene `progress.md` al día.
4. **Checkpoints**: cada tarea (o cada playtest, si el agente no informa un plan) es un commit `cpN` en la rama `agent/<fecha>`.
   - **Volver acá** deja el proyecto exactamente como en ese checkpoint y pausa el run;
   - **Retomar** sigue desde ahí.
5. **QA**: cuando el agente dice que el juego está terminado, un evaluador aparte lo revisa (ver abajo). Si no pasa, sus hallazgos vuelven al agente para otra vuelta.
6. **Fin**: cuando QA aprueba, se acaban las vueltas de QA o se agota un presupuesto, el run termina (con un presupuesto, antes el agente escribe un reporte final).
   - **Revisar cambios** lista los archivos; con doble clic se ve el diff contra el inicio;
   - **Aceptar todo** hace un commit final en `agent/<fecha>`. El merge lo hacés vos;
   - **Informe** muestra lo que midió el harness (ver abajo).

Los prompts que el harness le manda al agente durante un run (el objetivo, la siguiente tarea, *seguir con el objetivo*, la evaluación de QA y sus correcciones, el informe final) aparecen en el chat como líneas atenuadas con una etiqueta, por ejemplo *One-shot · siguiente tarea del plan*, no como mensajes que escribiste vos. **Ver prompt** abre el texto que recibió el agente.

## La pantalla One-shot

- **Barra de arriba**:
  - objetivo y fase;
  - barras de presupuesto: cuota del plan, tiempo, tokens, playtests;
  - la regla de cuota activa;
  - **Presupuestos**, **Cambiar de cuenta**, **Spec y progreso**, **Pausar**/**Retomar** y **Detener**.
- **Plan**: las tareas con su estado y su duración.
- **Actividad**: todo lo que pasó, con hora:
  - tool calls con su duración;
  - turnos ("Turno 3 · 4 min 12 s · 9 tools");
  - checkpoints, playtests, eventos de cuota y de presupuesto;
  - tu guía.
- **Costado**: la última captura de playtest, las verificaciones y la lista de checkpoints.
- **Barra de abajo**: resumen de archivos cambiados, **Revisar cambios**, **Aceptar todo**.

## Evaluador de QA

El agente que construye tiende a ser indulgente con su propio trabajo, así que el harness no toma sus verificaciones al pie de la letra.

- Cuando el agente dice que terminó, se abre una **sesión nueva** para un evaluador. No ve la conversación del que construye: solo el objetivo, el spec, las notas del que construye (como afirmaciones a verificar), las verificaciones que reportó y los criterios del juego con sus ejemplos de puntaje.
- El evaluador **juega el juego**: `run_scene` con inputs, input en vivo, `game_get`/`game_wait` para comprobar hechos, frames y errores, y lee el código. **No puede editar**: mientras evalúa, editar archivos, escenas o settings del proyecto y la shell están denegados.
- Responde con verificaciones, un puntaje por criterio y hallazgos concretos (qué falla, cómo reproducirlo, dónde). Su informe queda en `qa-<n>.md`.
- Su veredicto decide las verificaciones. El juego pasa cuando todas pasan y cada criterio llega a su mínimo.
- Un informe sin haber jugado no cuenta. Si el evaluador da verificaciones o puntajes pero en su turno no usó ninguna tool que juegue (`run_scene`, `game_input`, `game_step`, `game_script`, `game_ui_act`, `game_watch`, también desde sus subagentes), la vuelta no es concluyente: sus verificaciones no se aplican, la actividad lo dice y el run termina diciendo que el evaluador no llegó a un veredicto. El informe igual queda en `qa-<n>.md`.
- Si no pasa, el run vuelve a la sesión del que construye con las verificaciones que fallan, los criterios por debajo del mínimo y los hallazgos como próximo turno. Cuando vuelve a decir que terminó, empieza otra vuelta de QA.
- **Vueltas de QA** (Settings → One-shot, 2 por defecto) es cuántas evaluaciones tiene un run; 0 apaga el evaluador. Los turnos de QA cuentan para los presupuestos, y un run sin presupuesto termina sin otra vuelta.
- Mientras evalúa, la fase dice **Evaluando · vuelta de QA n**, la actividad muestra el veredicto y los hallazgos de cada vuelta, y **Pausar** funciona como siempre (Retomar vuelve a evaluar). El informe tiene una tabla con las vueltas.

## Guiar al agente

Cada run abre su propia pestaña en el dock, **One-shot · <objetivo>**, con el agente, la cuenta y el modelo que elegiste en el formulario. El formulario arranca con los de la pestaña activa del dock. **Modelo** ofrece el recordado para el One-shot y los que ya usaste con ese agente (o la lista entera del agente, si una pestaña tiene una sesión abierta con él), y el que elijas queda recordado para el One-shot. Con **Otros agentes para el spec y el QA**, el spec y las vueltas de QA pueden usar otro agente, cuenta o modelo: otro agente para el spec solo lo escribe, y el constructor arranca una sesión nueva desde él; otro agente o cuenta para el QA evalúa en su propio proceso, y después se retoma la sesión del constructor. Lo que escribís en el chat de esa pestaña le llega al agente del run, con las imágenes y archivos que adjuntaste; las demás pestañas siguen siendo chats normales. La pestaña del run no se puede cerrar mientras corre; al terminar queda como una sesión común, para leerla o cerrarla. Si el agente está en medio de un turno, el mensaje espera:

- la actividad muestra **guía · en cola: …** y el chat lo avisa;
- al terminar el turno sale, y la actividad muestra **guía · enviado: …**.

## Presupuestos

- **Tiempo**, **tokens** y **playtests**.
- Al 80 % avisa. Al 100 % le pide al agente el reporte final y el run termina.
- **Presupuestos**, en la barra de arriba, los cambia con el run en curso: 0 es sin límite, e **Ilimitado** los saca a todos. Si el run iba a cerrar por presupuesto y el nuevo alcanza, sigue.

## Loops

Si el agente se repite sin avanzar, el run le pide otro enfoque. Eso incluye:

- un check que falla igual;
- una tool call que falla con los mismos argumentos;
- el mismo cambio una y otra vez;
- la misma llamada `godot.*` (o ciclo de llamadas) que devuelve lo mismo tres veces seguidas en un turno.

Si vuelve a pasar, el run se pausa y espera que lo guíes. Las repeticiones se ajustan en **Settings → One-shot**.

## Archivos de spec, progreso y QA

Viven en `.godot_agent/oneshot/<id>/` dentro del proyecto: `spec.md`, `progress.md`, `qa-<n>.md` y, en `refs/`, las copias de los archivos de referencia.

- **Spec y progreso** los abre en pestañas, con **Mostrar en carpeta** y **Abrir con editor externo**. Tocar su ruta en el chat abre el mismo visor.
- Si el run tiene que seguir en una sesión nueva, el agente los relee.
- La carpeta tiene un `.gdignore`: no entra al dock FileSystem ni al export. Viaja en los checkpoints de la rama del agente; si no la querés en tu rama, borrala antes del merge.

## Criterios del juego

El agente sabe de entrada cómo se va a evaluar lo que hace:

- jugabilidad;
- funcionalidad;
- visual y feel;
- código.

Cada criterio tiene un peso y un puntaje mínimo de 0 a 10, que se cambian en **Settings → One-shot**.

## Cuota del plan

Si el agente informa la cuota de su plan (Claude Code lo hace):

- **Aviso** al 75 %.
- **Pausa** al 90 %: el run se pausa al terminar la tarea o el turno en curso, para no cortar una tarea a la mitad. Si nada de eso pasa en 10 minutos, o la cuota llega al 98 %, corta el turno igual y se pausa con un checkpoint `-quota`. El banner dice cuándo va a pausar.
- **Limitado**: al llegar al límite, el envío queda bloqueado con una cuenta regresiva, y un checkpoint `cpN-quota` guarda el estado. Cuando la ventana se reinicia, el run retoma solo o espera tu confirmación (**Settings → One-shot → Cuota del plan**). **Retomar** prueba enseguida.

Los umbrales se aplican a la ventana más llena que limita al modelo en uso. El límite semanal de un modelo (el de Fable, por ejemplo) solo cuenta mientras el run usa ese modelo.

### Cambiar de cuenta

Si tenés otra cuenta, no hace falta esperar el reinicio. Abrí **Cambiar de cuenta** en la barra de arriba. Lista las cuentas y los agentes que configuraste en **Ajustes** y en el menú del agente del dock, con la que está en uso marcada y la última cuota vista de cada una (**38 % libre**, **agotada, se libera en 2 h**):

- **otra cuenta del mismo agente**: el harness relanza el agente con esa cuenta y retoma **la misma sesión** (`session/load`), así el agente conserva su contexto. Con Claude Code, antes copia la sesión a la carpeta de esa cuenta;
- **otro agente** (bajo **Otro agente (sesión nueva)**): pregunta antes, porque ese agente no puede cargar esta conversación. El run sigue en una sesión nueva con el resumen del plan;
- **Iniciar sesión con otra cuenta · <método>** corre el login del agente desde el editor. Al terminar, el run sigue;
- **Ya inicié sesión con otra cuenta (en una terminal)**: para cuando lo hiciste vos (`claude` y después `/login`).

Cada cambio olvida la cuota de la cuenta anterior. Si el agente no puede cargar la sesión con la cuenta nueva, el run sigue en una sesión nueva con el resumen del plan.

Fuera de un One-shot, el dock muestra el mismo botón **Cambiar de cuenta** al lado del anillo de la cuota cuando llegás al límite.

#### Cuentas de reserva

Si tenés más de una cuenta del mismo agente, activá **Ajustes → One-shot → Cuota del plan → Cuando se agota una cuenta, seguir el One-shot con la siguiente cuenta del mismo agente**. Cuando el run llega al umbral de pausa o al límite del plan, no se pausa: pasa solo a la siguiente cuenta del mismo agente, en el orden del menú del agente del dock, y retoma la misma sesión. Saltea las cuentas que siguen agotadas o en el umbral. El run solo se pausa cuando no queda ninguna. La actividad dice qué cuenta tomó cada tramo.

> **Antes, revisá los términos del proveedor.** Los planes de suscripción prohíben eludir sus límites de uso. Rotar cuentas cuando se acaba la cuota, o usar varias suscripciones personales juntas para tener más capacidad, puede hacer que limiten o suspendan las cuentas: los controles contra abusos de los proveedores cruzan IP, equipo y método de pago. Tener cuentas separadas por contexto (personal y trabajo) no es lo mismo. Para seguir pasado un límite sin ese riesgo, cambiá a otro agente o usá una API key (pago por uso). El menú **Cambiar de cuenta** y este ajuste muestran el mismo aviso.

## Cerrar el editor con un run en curso

El run se guarda en `user://` mientras corre. Si el editor se cierra o se cae:

- al reabrirlo, el run vuelve a la pantalla One-shot con su actividad y un aviso en el chat;
- si estaba esperando la cuota, sigue esperando y retoma solo a la hora del reinicio. **Retomar** o **Cambiar de cuenta** evitan la espera;
- si no, queda en pausa: **Retomar** reabre la sesión del agente (o una nueva con el resumen del plan);
- **Detener** lo da por terminado.

El botón **Reintentar** del dock, durante un One-shot, retoma el run en su propia sesión.

## El informe

Cuando el run termina, **Informe** muestra lo que midió el harness, no lo que dice el agente:

- duración por tarea;
- tiempos: trabajando, turnos (promedio y el más largo), esperando la cuota, en pausa o revisando el spec;
- tokens y playtests;
- tools con usos, fallas y tiempo;
- cuántas veces falló cada verificación;
- permisos, errores, pausas por cuota, loops, cambios de cuenta y archivos cambiados;
- con un modo del proyecto para el constructor, lo que negó, como **Denegado por el modo del proyecto**.

Se guarda en `user://godot_agent/oneshot/<id>.report.json` para comparar corridas, y **Copiar Markdown** lo copia.

## Sin git

Sin git, o con un repo sin commits, no hay checkpoints. El harness lo avisa antes de empezar.
