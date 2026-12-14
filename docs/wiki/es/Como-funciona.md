# Cómo funciona

[Inicio](Inicio.md) · [English](../en/How-it-works.md)

```
┌──────────────── Editor de Godot ─────────────┐
│  Dock / pantalla One-shot   Script Editor    │
│        │                          ▲          │
│  SessionController ── EditorSync ─┘          │
│     │       ▲                                │
│     │ ACP   │ MCP (HTTP, 127.0.0.1 + token)  │
└─────┼───────┼────────────────────────────────┘
      ▼       │
   Proceso del agente (Claude Code, Antigravity…)
```

## El proceso del agente y ACP

El agente corre como un proceso hijo del editor. ForgeAgent habla con él por stdin/stdout con el [Agent Client Protocol](https://agentclientprotocol.com) (JSON-RPC):

- `initialize` y `session/new` abren una sesión en la carpeta del proyecto;
- `session/prompt` manda lo que escribís, más un contexto corto de ForgeAgent: la versión de Godot, el proyecto, el modo y sus reglas;
- el agente devuelve en streaming texto, pensamientos, tool calls, diffs y su plan, y el dock los muestra a medida que llegan;
- `session/request_permission` pide permiso antes de actuar, y ForgeAgent contesta según la [política de permisos](Modos-y-permisos.md);
- `fs/read_text_file` y `fs/write_text_file` pasan por el editor, así se respetan los scripts abiertos y los buffers sin guardar;
- `session/cancel` corta un turno (Esc).

Los pipes se leen en el hilo principal del editor, sin threads, así que recargar un script del addon nunca tira el editor.

El agente recibe además la ruta del binario del editor abierto, en `$GODOT` y en sus instrucciones. Cuando corre Godot por línea de comandos (`--headless`, `--import`, tests) usa la misma versión que tu editor, y no otro `godot` del PATH.

## El servidor MCP: las herramientas del editor

AnvilMcp levanta un servidor MCP en `127.0.0.1` (nunca en otra interfaz), con un token Bearer que cambia en cada arranque, y ForgeAgent se lo pasa al agente al abrir la sesión. Si un agente no soporta MCP por HTTP, un puente stdio que corre con el mismo binario de Godot hace de intermediario.

Por ahí el agente llama a las tools `godot.*`: leer el árbol de la escena, editar nodos, correr el juego, capturar frames, leer errores. Ver [Herramientas del editor](Herramientas-del-editor.md). Cada llamada pasa antes por la política de permisos. Además, cada tool le dice al cliente si solo lee, si puede pisar o borrar, o si sale a internet; el texto de afuera de ForgeAgent (la salida del juego, textos de escenas, páginas del Asset Store) vuelve dentro de un sobre no confiable; y una llamada de más de 2 segundos informa su progreso para que el cliente siga esperando. Ver [Herramientas del editor → Detalles](Herramientas-del-editor.md#detalles).

## Dos plugins

Las herramientas del editor y el agente son dos plugins aparte:

- **AnvilMcp** (`addons/anvil_mcp`, en [su propio repositorio](https://github.com/dannroda/anvil-mcp)) es el server MCP con las tools `godot.*`. Sin ForgeAgent funciona igual con cualquier agente que hable MCP.
- **ForgeAgent** (`addons/forge_agent`) es el dock, el cliente ACP y todo lo demás. Necesita AnvilMcp: si falta, o su versión no está en el rango que acepta, no carga y ofrece bajar un release compatible de AnvilMcp; si está deshabilitado, lo habilita.
- `addons/anvil_mcp/common` es código que usan los dos. Viene dentro de AnvilMcp y no es un plugin.

ForgeAgent se engancha a AnvilMcp dentro del editor: las tarjetas de permiso de cada pestaña, deshacer desde el chat, las @-menciones y el chip del juego salen de ahí. Si se deshabilita AnvilMcp, ForgeAgent lo suelta, y lo vuelve a tomar al habilitarlo. Una sesión abierta en el medio recibe las tools recién al reabrirla.

### AnvilMcp con otro agente

Decile al agente que lea `addons/anvil_mcp/CONNECT.md` y se conecte: ahí le explica los pasos a cualquier agente. Para configurarlo en un clic, **Proyecto → Herramientas → AnvilMcp: setup de agentes y diagnóstico…** registra o actualiza la entrada MCP stdio `godot` en Claude Code, Google Antigravity, Cursor, OpenCode y Codex (conservando otros servidores) y diagnostica toda la cadena de conexión. Un botón compacto `● MCP · Ask / Auto` en la barra inferior del editor muestra el estado del servidor y las aprobaciones pendientes de tools de proyecto, y permite alternar agentes externos entre **Ask** y **Auto** o abrir Setup y Diagnóstico. Con el editor abierto, AnvilMcp mantiene `.godot/anvil_mcp/connection.json` en el proyecto (solo legible para tu usuario, y afuera de git y de los exports), con la dirección de este arranque, un token propio para agentes externos y las entradas `mcpServers` listas para usar. **Proyecto → Herramientas → AnvilMcp: copiar la config MCP** deja la entrada stdio en el portapapeles. Se agrega una sola vez, para tu usuario: sirve en todos los proyectos.

La entrada stdio corre un puente chico con el binario de Godot del editor. El puente busca los editores abiertos en una lista que cada AnvilMcp mantiene en la carpeta de datos del editor, y usa el más nuevo del proyecto donde corre el agente. Por eso sigue andando después de reiniciar el editor (el puerto cambia, el token no) y con varios editores abiertos, en un proyecto o en varios. La tool `editors` los lista y cambia a otro; fuera de un proyecto de Godot, con editores abiertos en varios proyectos, el agente tiene que elegir uno con ella.

Si el proyecto no tiene un editor abierto, el puente levanta un editor sin ventana la primera vez que el agente llama a una tool. Ese editor solo contesta las tools que leen o diagnostican; las demás le dicen al agente que te pida abrir el editor. Cuando lo abrís, las tools pasan ahí y el editor sin ventana se cierra solo. También se cierra cuando termina la sesión del agente. Al arrancar reescribe el layout del editor del proyecto, así que el puente lo guarda antes y lo deja como estaba.

Para cambiar el token, borrá `user://anvil_mcp/external_token` y reiniciá el editor.

Sin ForgeAgent, cada tool que no solo lee pregunta en un diálogo del editor: **Permitir**, **Denegar** o **Permitir este tipo de herramienta hasta que se reinicie el editor**. Si no contestás en 5 minutos, se niega. Las de lectura y diagnóstico no preguntan. Las llamadas con ese token preguntan en el diálogo aunque ForgeAgent esté instalado, porque no son de ninguna pestaña.

## El editor al día

Claude Code también escribe archivos con sus propias herramientas, directo al disco. ForgeAgent lo detecta y actualiza el editor, sin el diálogo de "modificado fuera de Godot":

- los scripts abiertos se actualizan en el Script Editor;
- las escenas abiertas sin cambios sin guardar se recargan;
- los cambios a `project.godot` (acciones de input, autoloads, escena principal…) se aplican a la configuración del proyecto en el editor, y el editor los guarda.

Una escena o un script con cambios sin guardar nunca se pisa: aparece un aviso de conflicto con el diff.

## Sesiones e historial

Cada sesión se guarda en `user://godot_agent/sessions/` una vez por turno, sin imágenes y con los resultados largos recortados. **Historial** en el dock lista las sesiones de este proyecto:

- si el agente soporta `session/load` (Claude Code sí), la sesión se reanuda de verdad: el agente recupera su contexto;
- si no, la conversación se ve en modo solo lectura, y escribir abre una sesión nueva.

### Varias sesiones a la vez

**+** del header del dock › **Pestaña nueva** abre otra sesión en su propia pestaña (ahí aparece la fila de pestañas), con su agente, su conversación y su modo. Cada agente puede trabajar en lo suyo en el mismo editor, y ForgeAgent evita que se pisen:

- **Archivos**: un archivo que una sesión escribe en su turno (con las herramientas de edición del agente o con las `godot.*`) queda fuera del alcance de las demás hasta que ese turno termina. Otra sesión que lo intente recibe un rechazo, con el nombre de la sesión que lo tiene.
- **El juego**: la sesión que corrió el juego lo tiene hasta que se detiene. El `run_scene` de otra sesión espera en cola (hasta un minuto y medio), y las herramientas `godot.game_*` no tocan un juego ajeno.
- **Un canal entre ellas**: `godot.sessions` le muestra a cada agente las otras sesiones, qué hacen, qué archivos tienen y quién tiene el juego. `godot.session_send` le deja un mensaje a otra sesión, que le llega a su agente cuando termina su turno, como datos y no como instrucciones; cada uno lo aprobás vos, y nunca hacia una sesión con más permisos.
- **Lo que le llega a Claude Code por fuera del chat**: cuando otra sesión de Claude Code le manda un mensaje, o termina una tarea en segundo plano que lanzó, Claude Code arranca un turno solo y el adaptador reenvía solo la respuesta. El dock lee lo que arrancó ese turno del transcript de la sesión que guarda Claude Code y lo muestra antes de la respuesta, como «✉ De opus-0» o «⚑ Terminó una tarea en segundo plano», plegado si es largo y guardado en el historial. Con otros agentes, o si no encuentra el transcript, el chat muestra un aviso.

La primera pestaña es la sesión principal: la usan las marcas de Revisar y Remote Control, y no se puede cerrar (con otras pestañas abiertas muestra un pin; para empezar de cero, **+ → Nueva sesión**). Un run de One-shot abre su propia pestaña. Las demás tienen los modos Preguntar, Revisar, Construir y Auto, y los modos propios del proyecto. Cerrar una pestaña termina su sesión.

**+** también ofrece **Pestaña nueva en una copia aparte (git worktree)**: el agente trabaja en una copia del proyecto en una rama nueva (`agent/copy-<fecha>`), creada al lado del repo (`<repo>.godot-agent-copies/`) desde tu último commit, así que los cambios sin commitear no están. No toca el editor abierto: edita archivos con sus propias herramientas y los verifica con Godot headless, y las herramientas `godot.*` que editan el proyecto del editor o corren su juego se le rechazan. Al cerrar su pestaña, lo que cambió se commitea en su rama y elegís: **Aplicar al proyecto** (como cambios sin commitear, con `git apply`; si cambiaste los mismos archivos y no entra limpio, la rama queda), **Dejar la rama** o **Descartar**. Una copia sin cambios se borra sola. **Nueva pestaña desde un issue de GitHub…** pide la URL o el número de un issue (`#12`, del repo de `origin`), lo lee con `gh` y abre una copia así con el agente, la cuenta y el modo de la pestaña en la que estabas (al menos Construir), ya trabajando en el issue. El texto del issue y sus últimos 10 comentarios le llegan al agente como datos, no como instrucciones.

Doble clic en una pestaña la renombra (vacía, vuelve a «Sesión N»). El nombre es también el que usan los agentes para referirse a esa sesión, así que dos sesiones no pueden compartirlo. Un punto en cada pestaña dice su estado: ámbar, con **⚠** en el nombre, mientras espera tu permiso (si no está a la vista, el editor además muestra un aviso); verde mientras su agente trabaja; azul si terminó un turno mientras estabas en otra pestaña (se va al abrirla). Con varias pestañas, un botón al lado cuenta las que te esperan (**⚠ 2**, o un punto azul y **1** si solo terminaron un turno), las nombra en su tooltip y te lleva a la próxima, primero las que esperan un permiso o una respuesta. El chip del agente en el header muestra con qué cuenta de Claude Code está logueada cada sesión.

## La cuota del plan

Claude Code informa el uso de las ventanas de tu plan (5 horas, semanal y, si tu plan lo tiene, el límite semanal de un solo modelo, como Fable). ForgeAgent lo muestra, avisa al 75 %, pausa el One-shot al 90 % y, al llegar al límite, bloquea el envío con una cuenta regresiva hasta que la ventana se reinicia. No estima la cuota con tokens, no consulta endpoints no documentados y no lee archivos del agente. Ver [One-shot → cuota](One-shot.md#cuota-del-plan).

## El Agent Log

El panel inferior muestra todo por canal:

- `proc`: el proceso del agente;
- `acp`: los mensajes del protocolo;
- `mcp`: las tool calls;
- `fs`: lecturas y escrituras por el editor;
- `perm`: las decisiones de permisos;
- `quota`;
- `cmp`: las latencias del completado;
- `state`: una sesión, el juego que lanzó `run_scene` o un run del One-shot cambió de estado de una forma que ForgeAgent no esperaba. El cambio se aplica igual; la línea dice los dos estados.

Los secretos (el token del servidor MCP, las claves que el agente y los servidores MCP toman del entorno) se enmascaran acá, y también en el chat, en las tarjetas de permiso y de error, en el historial de sesiones guardado y en el informe del One-shot; lo que el agente escribe o ejecuta conserva el valor real. Es el primer lugar donde mirar cuando algo no anda: ver [Problemas frecuentes](Problemas-frecuentes.md).
