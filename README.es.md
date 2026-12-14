<img src="docs/images/banner-es.svg" alt="ForgeAgent: un agente de código dentro del editor de Godot" width="100%">

[English](README.md) · **Español**

![El dock Agent al lado de una escena 2D: el agente leyó la escena, editó un script y conectó una señal con las herramientas del editor](docs/images/es/overview.png)

**ForgeAgent** es un addon de editor para Godot 4 (proyectos en GDScript y en C#) que conecta un agente de código (Claude Code, Google Antigravity, Codex o cualquier agente que hable [ACP](https://agentclientprotocol.com)) con el editor. Claude Code está probado de punta a punta y Google Antigravity con un recorrido real de una sesión; Codex todavía no se verificó. Conversás con el agente en un dock, y el agente puede ver y cambiar el proyecto con las herramientas del propio editor:

- leer escenas y scripts, la selección y los errores, y armarse un mapa ordenado de los archivos relacionados con lo que está haciendo;
- editar nodos y propiedades, cada cambio un paso de deshacer;
- correr el juego con inputs simulados, por tiempo o por frame de física para que una prueba dé siempre lo mismo, en un dispositivo simulado (un teléfono, una Steam Deck, otro idioma) o como varias instancias a la vez para multijugador, y mirar capturas de frames, también desde otra cámara o ángulo (un clic en el chat la abre en grande);
- importar modelos 3D (`.glb`, o `.gltf` con sus archivos, como un export de Blender) después de revisarlos, mirarlos en una tarjeta 3D en el chat que se puede girar y acercar, y ubicarlos en la escena;
- hacer el bake de navegación, lightmaps y oclusores, y exportar con los presets del proyecto en un Godot headless aparte;
- verificar su propio trabajo: cada resultado de una tool trae los errores del editor que aparecieron desde la llamada anterior, hay validadores de física y de TileMaps, y un **Playtest** contesta si pasó, si falló o si no se pudo probar, con evidencia que ForgeAgent contrasta con lo que el agente hizo de verdad (y un video si querés). Un playtest que pasa deja una regresión que se puede repetir sin el agente (varias veces cada una, para encontrar las inestables), con invariantes comprobados en cada frame y presupuestos de rendimiento; **Medir regresiones** dice cuántos bugs chicos atraparían, y un workflow de GitHub Actions generado las corre en cada push. Detectores dentro del juego avisan de transforms con NaN, cuerpos fuera del mundo, caídas sin fin, frames largos y un HUD por encima de su máximo, y el agente puede usar los menús del juego, jugar por turnos o correr un script adentro del juego para reaccionar en el mismo frame;
- encontrar las funciones de GDScript más calientes de un run (llamadas, tiempos y si tienen tipos) para elegir qué optimizar y medir el cambio. Godot no les da esos datos a los plugins, así que se leen por una API interna del editor que una versión futura de Godot puede cambiar (la tool lo avisa). Además el profiler hace más lenta cada llamada, así que los tiempos sirven para comparar funciones entre sí. Para un juego lento por el render o la física, o que pierde nodos, mide en cambio el tiempo de frame, los draw calls, la física y los nodos huérfanos;
- depurar el juego con el debugger de scripts: poner breakpoints, leer la pila y las variables donde paró, y avanzar paso a paso;
- revisar código y dejar hallazgos en el Script Editor, y pedirle a otro agente una segunda opinión de solo lectura sobre un turno o un plan;
- seguir la forma de trabajar de cada proyecto: modos del proyecto que limitan lo que el agente puede escribir, recetas, checks al terminar cada turno, hooks, reglas por archivo y herramientas propias en GDScript, todo compartido por git y aprobado en cada máquina antes de que corra nada;
- trabajar en proyectos C# con Godot .NET: compila con `dotnet build` y recibe los errores por archivo y línea, crea scripts `.cs`, y el completado inline también anda en los `.cs`;
- compilar, probar e instalar la GDExtension de un proyecto (godot-cpp o gdext): los builds nuevos se prueban en un Godot headless aparte, así un crash no tira el editor, y se cargan reiniciando el editor con un supervisor de crashes que vuelve atrás un build que se cae al arrancar. Probado en Linux; Windows y macOS todavía sin verificar;
- usar los servidores MCP de otros programas (Blender, una base de datos…), configurados en Settings con sus propios permisos;
- buscar, instalar y activar addons de Godot del [Asset Store](https://store.godotengine.org) (el agente también los puede sugerir);
- manejar los plugins, marketplaces, servidores MCP y skills de Claude Code desde la ventana **Extensiones**, con skills de Godot a un clic, y compartir una skill con todos los agentes (Google Antigravity, Codex…) con un clic;
- arrancar desde un issue de GitHub: una pestaña nueva trabaja en él en una copia aparte del proyecto, y al cerrarla podés pushear, abrir un pull request y que el agente lo siga arreglando (checks que fallan, conflictos, comentarios de revisión) hasta que se pueda mergear. Nunca mergea;
- probar variantes en paralelo ("tres versiones del salto"): cada una trabaja en su pestaña y su copia del proyecto, y las regresiones guardadas del proyecto las juzgan;
- recorrer los cambios de un turno de a uno con **Conservar** y **Rechazar**, o comentar cualquier línea y mandarle los comentarios al agente; mencionar `@changes`, `@commit:<sha>` o `@terminal:<id>` para darle el diff sin commitear, un commit o la salida de una terminal;
- trabajar en varias sesiones a la vez, una por pestaña del dock, cada una con su agente y su cuenta: por ejemplo Claude Code con tu cuenta personal en una pestaña y la del trabajo en otra, o Google Antigravity al lado de Claude Code. Las sesiones no se pisan: un archivo que una está editando en su turno queda fuera del alcance de las demás, y el juego corre para una a la vez. Cuando un plugin o un ajuste necesita reiniciar el editor, el agente lo puede pedir con un motivo que ves antes, y las pestañas vuelven con sus sesiones. Un punto de color en cada pestaña dice cuál te está esperando, cuál trabaja y cuál terminó, los cambios de cada turno distinguen lo que escribió otra sesión mientras tanto, y el encabezado muestra cuánto cuesta la sesión cuando el agente lo informa;
- abrir las mismas sesiones en una ventana aparte, fuera del editor (experimental, **⋯ → Abrir en una ventana aparte**), con una barra lateral de sesiones, su agente, cuenta, modo y estado, y lo que cambió y costó cada cuenta.

Tiene cinco modos: **Preguntar**, **Revisar**, **Construir**, **Auto** (Construir que corre sin preguntar los comandos de shell que tus reglas permiten) y **One-shot**, además de **Plan** para recibir un plan que aprobás antes de construir. Plan, Construir y Auto son botones en el composer; los demás están en **Más ▾**, más los [modos del proyecto](docs/wiki/es/Modos-y-permisos.md#modos-del-proyecto) que defina cada proyecto. El One-shot persigue un objetivo entero ("Pong de 2 jugadores con puntaje") con plan, presupuestos, checkpoints git y playtests.

- Dos plugins: <img src="docs/design/branding/logos/forge_agent_tile.svg" alt="" width="18" height="18"> **ForgeAgent** (el dock, el cliente del agente) y <img src="docs/design/branding/logos/anvil_mcp_tile.svg" alt="" width="18" height="18"> **AnvilMcp** ([en su propio repositorio](https://github.com/dannroda/anvil-mcp): el server MCP con las herramientas `godot.*` del editor, incluyendo ediciones atómicas con `godot.batch`, el indicador `● MCP · Ask / Auto` en la barra inferior del editor y **Proyecto → Herramientas → AnvilMcp: setup de agentes y diagnóstico…**). AnvilMcp funciona con cualquier agente que hable MCP; ForgeAgent necesita AnvilMcp y ofrece instalarlo. Ver [Cómo funciona → Dos plugins](docs/wiki/es/Como-funciona.md#dos-plugins).
- 100 % GDScript con tipos estáticos: sin GDExtension ni dependencias.
- Solo vive en el editor: nada del addon llega a un juego exportado.
- ForgeAgent nunca hace merge ni push por su cuenta (la única excepción es **Pushear y abrir un PR**, apagado por defecto, que elegís vos al cerrar una copia aparte), nunca guarda claves en el proyecto, git ni `EditorSettings` (los perfiles solo guardan referencias `$VARIABLE` o `secret:NOMBRE`; las claves del almacén local viven fuera del proyecto con permisos `0600`) y no lee las credenciales del agente (para nombrar las cuentas lee solo el email que Claude Code guarda en su configuración). No tiene telemetría: lo que compartís va al agente que elegís y a su proveedor. El texto que viene de afuera del harness (la salida del juego, textos de escenas, páginas del Asset Store) le llega al agente en un sobre marcado como datos no confiables, no como instrucciones. Detalles en [PRIVACY.es.md](PRIVACY.es.md); para reportar una vulnerabilidad, [SECURITY.md](SECURITY.md).
- La interfaz está en inglés y en español: sigue el idioma del editor y se cambia en Settings.
- El chat muestra el Markdown del agente: tablas, listas, citas y bloques de código con resaltado y botón para copiar.

> Estado: están implementados los hitos de [`GODOT_AGENT_HARNESS_SPEC.md`](GODOT_AGENT_HARNESS_SPEC.md) (M0–M8c) y lo que se sumó después (playtesting incluido); lo más nuevo sigue en revisión. Falta probar a mano: Windows, macOS y algunos detalles de Antigravity. El avance y cómo se verificó cada parte: [`docs/progress.md`](docs/progress.md). Las decisiones de diseño: [`docs/decisions.md`](docs/decisions.md).

## Documentación

La [wiki](docs/wiki/es/Inicio.md) explica cómo funciona ForgeAgent y cómo usar cada parte:

- [Primeros pasos](docs/wiki/es/Primeros-pasos.md): instalar, iniciar sesión, primera conversación.
- [Cómo funciona](docs/wiki/es/Como-funciona.md): el proceso del agente, ACP, el servidor MCP y cómo el editor se mantiene al día.
- [Modos y permisos](docs/wiki/es/Modos-y-permisos.md): los modos y los modos del proyecto, planes, checks, hooks, recetas, reglas por archivo, los cambios de un turno, la matriz de permisos.
- [Herramientas del editor (MCP)](docs/wiki/es/Herramientas-del-editor.md): cada tool `godot.*` y las herramientas propias del proyecto.
- [One-shot](docs/wiki/es/One-shot.md): plan, spec, presupuestos, checkpoints, cuota, cambio de cuenta, informe.
- [Revisar](docs/wiki/es/Revisar.md): hallazgos, playtests y regresiones.
- [Completado inline](docs/wiki/es/Completado-inline.md), local o con un LLM.
- [Settings y perfiles](docs/wiki/es/Settings.md): dónde se guarda cada cosa, perfiles de agentes, una cuenta por pestaña, export y actualizar.
- [Problemas frecuentes](docs/wiki/es/Problemas-frecuentes.md): limitaciones conocidas por versión de Godot.

## Requisitos

- **Godot 4.7 o más nuevo.** Se prueba en 4.7.2, 4.8-stable y Godot .NET 4.7.2. El dock soporta Godot 4.7.x y 4.8.x; la ventana aparte apunta a la estable más reciente de Godot.
  Problema conocido en Godot 4.7.2: el guardado de escenas con vista previa (Ctrl+S) puede hacer que el motor imprima `Condition "p_I->data != this" is true` (`list.h`); en un proyecto sin el addon salió en cada guardado. En sesiones donde un agente estaba cambiando el proyecto, el editor a veces se cerró justo después de uno de esos guardados. Esa caída nunca se vio sin el addon; que venga del mismo error del motor es probable, pero no está confirmado. Los guardados del propio addon no usan la vista previa, pero Ctrl+S es del editor. Godot 4.8-beta2 y 4.8-beta3 siguen imprimiendo el error; 4.8-beta2 no se cayó en 12 corridas.
- **Para proyectos en C#**, la versión .NET de Godot y el SDK de .NET (`dotnet`).
- **Un agente ACP.** Para Claude Code:
  - Node.js con `npx`. El perfil por defecto corre `npx -y @agentclientprotocol/claude-agent-acp`;
  - una cuenta de Claude Code: la que ya usa `claude` en la máquina, una con la que iniciás sesión desde el dock, o una API key (guardada en el almacén local fuera del proyecto o en una variable de entorno, desde **Settings → Agentes → + Por API key…**). Con varias cuentas (una carpeta de configuración cada una, como `~/.claude-profiles/trabajo`), cada pestaña del dock elige la suya desde el menú del agente.
- **git**, solo para los checkpoints del One-shot.
- Linux. macOS y Windows deberían andar, pero todavía no se verificaron.

## Instalación

1. Bajá `forge-agent-vX.Y.Z.zip` del [último release](https://github.com/dannroda/forge-agent/releases/latest) (hasta la 0.7.0 se llamaba `godot-agent-harness-vX.Y.Z.zip`) y `anvil-mcp-vX.Y.Z.zip` de los [releases de AnvilMcp](https://github.com/dannroda/anvil-mcp/releases), y descomprimí los dos en tu proyecto, de forma que `addons/forge_agent/` y `addons/anvil_mcp/` queden en su carpeta `addons/`. Si instalás solo ForgeAgent, al habilitarlo ofrece bajar un AnvilMcp compatible. Con [godot-manager](https://github.com/dannroda/godot-manager): `godot-manager plugins add github:dannroda/anvil-mcp` y `godot-manager plugins add github:dannroda/forge-agent`. Desde un clon del repo (`git clone --recurse-submodules`: AnvilMcp es el submódulo `addons/anvil_mcp`), copiá esas dos carpetas; no copies `addons/godot_agent_dev/`: es el plugin de pruebas del repo.
2. **Proyecto → Configuración del proyecto → Plugins**: habilitá **AnvilMcp** y **ForgeAgent**.
3. Aparecen tres superficies:
   - el dock **Agent** (a la derecha);
   - el panel inferior **Agent Log**;
   - la pantalla **One-shot** (arriba, junto a 2D/3D/Script).
4. En el dock, **Agregar** uno de los agentes sugeridos: con Claude Code, eso arranca la sesión (la primera vez `npx` descarga el adapter, puede tardar un minuto). O configurá uno en Settings → Agentes y tocá **Iniciar sesión**.

Las versiones nuevas aparecen como un aviso en el dock, con **Actualizar** (ver [Actualizar el addon](docs/wiki/es/Settings.md#actualizar-el-addon)).

El addon no escribe nada en `project.godot`. La única excepción es un autoload de playtest temporal, que existe solo mientras ForgeAgent corre el juego.

## Para empezar

Abrí el dock **Agent** (la sesión arranca después de **Agregar**, o con **Iniciar sesión** cuando ya tenés un agente) y elegí un modo con los botones a la izquierda del composer (**Plan**, **Construir**, **Auto**, y **Más ▾** para el resto).

### Preguntar y Construir

**Preguntar** responde sobre el proyecto: "¿cuántos nodos tiene Main.tscn?". El agente lee la escena con las herramientas del editor; en este modo no puede cambiar nada.

**Construir** cambia el proyecto: "agregá un contador de oleadas al HUD". El chat muestra el plan del agente, cada herramienta que usa (las `godot.*` trabajan a través del editor) y el diff de cada archivo. Los cambios en escenas aparecen al toque en el árbol de la escena, y Ctrl+Z deshace cada uno.

<img src="docs/images/es/chat.png" alt="Una conversación en Construir: el plan, cinco herramientas, el diff de spawner.gd y la respuesta del agente" width="360">

Después de un turno, un script que cambió el agente muestra cada cambio en el margen del Script Editor: **✓** lo conserva y **✗** deshace solo ese cambio. Ver [Cambios de cada turno](docs/wiki/es/Modos-y-permisos.md#cambios-de-cada-turno).

![spawner.gd en el Script Editor con dos cambios del último turno del agente, cada uno con ✓ y ✗ en el margen, y la barra de estado que dice 2 para revisar](docs/images/es/turn-marks.png)

### Primero el plan

Escribí lo que querés y tocá **Planificar** (o escribí `/plan …`): el agente responde con un plan para aprobar, con criterios de aceptación jugables ("CUANDO un asteroide choca la nave, EL JUEGO DEBE mostrar la pantalla de game over"). Con **Verificar los criterios jugando** marcada, **Aprobar y construir** lo construye y después un agente juega una vez por criterio; lo que falla vuelve al agente para arreglarlo. Ver [Aprobar el plan del agente](docs/wiki/es/Modos-y-permisos.md#aprobar-el-plan-del-agente).

<img src="docs/images/es/plan.png" alt="Una tarjeta de plan lista para construir: el plan de una pantalla de game over con dos criterios de aceptación, Verificar los criterios jugando (2) marcada y los botones Aprobar y construir, Editar, Seguir planeando y Segunda opinión" width="360"> <img src="docs/images/es/plan-verified.png" alt="El mismo plan aprobado: cada criterio con ✓ después de su playtest, y abajo el turno de construir" width="360">

### Permisos

Cada acción que cambia algo pregunta antes, con una tarjeta en el chat: permitirla una vez, por el resto de la sesión, o denegarla. **Settings → Permisos** define qué permite, pregunta o deniega cada modo, por grupo de herramientas.

<img src="docs/images/es/permission.png" alt="Una tarjeta de permiso en modo Construir para un git commit que el agente quiere correr, con los botones Permitir una vez, Denegar y Denegar con motivo" width="360">

![La matriz de permisos en Settings: una fila por grupo de herramientas, una columna por modo](docs/images/es/settings.png)

### Modos del proyecto

Un modo del proyecto es un `.json` en `res://agent_modes/` que le pone nombre a una forma de trabajar ("Diseño de niveles", "Shaders", "Solo tests") sobre un modo fijo, y solo puede quitar permisos: qué archivos puede escribir el agente, y la shell. Aparece en el selector de modo del composer, bajo **Modos del proyecto**. El agente también puede proponer el cambio con `godot.request_mode`; decidís con una tarjeta que avisa si el destino puede hacer más sin preguntar. Ver [Modos del proyecto](docs/wiki/es/Modos-y-permisos.md#modos-del-proyecto).

<img src="docs/images/es/modes.png" alt="Los botones de modo del composer Plan, Construir y Auto, con Más ▾ abierto: Preguntar, Revisar y One-shot, y bajo Modos del proyecto Diseño de niveles (Construir), Shaders (Construir) y Solo tests (Auto), con Diseño de niveles elegido" width="360"> <img src="docs/images/es/mode-request.png" alt="El agente pide pasar de Preguntar a Diseño de niveles (Construir): la tarjeta dice qué edita el modo, avisa con Más permisos que puede editar archivos, cita el motivo del agente y ofrece Pasar a Diseño de niveles (Construir) y Quedarse en Preguntar" width="360">

### Revisar

**Revisá** una carpeta o un grupo de archivos: el agente los lee sin cambiar nada, y cada hallazgo aparece como una marca en el Script Editor, con **Aplicar arreglo**, **Preguntar** y **Descartar**. **Arreglar en modo Construir** le pasa todos los hallazgos al agente.

![Un hallazgo de la revisión en el Script Editor: get_node en cada frame, con el arreglo sugerido y los botones Aplicar arreglo, Preguntar y Descartar](docs/images/es/review.png)

### One-shot

Elegí **One-shot** en el dock, escribí el objetivo en la pantalla **One-shot** (arriba, junto a 2D/3D/Script) y arrancá. El agente planifica, construye, prueba el juego y deja cada paso como un checkpoint git en su propia rama. Ver [One-shot](docs/wiki/es/One-shot.md).

Las capturas salen de `tests/docs_shots.sh`, con un agente falso y la escena de demo de `tests/docs_demo/`.

## Desarrollo

```sh
G=/ruta/a/godot   # 4.7.2 o 4.8
$G --headless --path . --import
$G --headless --path . --script tests/run_all.gd            # unitarios
$G --headless --path . --script tests/acp_session_check.gd  # ACP contra el agente falso
$G --headless --path . --script tests/oneshot_check.gd      # loop del One-shot
tests/run_in_xvfb.sh $G --godot-agent-cycle-test             # editor en Xvfb: habilitar/deshabilitar 5 veces sin huérfanos
```

Los textos de la interfaz se escriben en inglés en el código, con `I18n.t("…")`. Las traducciones están en `addons/anvil_mcp/common/i18n/<idioma>.po`, compartidas por los dos plugins, y `tests/unit/test_i18n.gd` falla si un texto no tiene traducción al español. Lo que lee el agente (prompts, descripciones y resultados de las tools) va solo en inglés.

### CI y releases

- **CI** (`.github/workflows/ci.yml`): en cada push a `main` y en cada pull request corren, headless, los unitarios, el check de ACP, el del One-shot, las regresiones de playtest guardadas (por línea de comandos) y el ciclo de habilitar y deshabilitar el plugin, en Godot 4.7.2 y 4.8-stable. En las mismas versiones, un editor en Xvfb corre los checks del juego (`--godot-agent-run-test`), de Revisar (`--godot-agent-review-test`), del aviso por un error en un juego que corrés a mano (`--godot-agent-run-error-test`), de las tools del debugger de scripts (`--godot-agent-debug-test`) y de la sincronización editor ↔ disco (`--godot-agent-external-test`). Los tests de C# corren en Godot .NET 4.7.2.
- **Release** (`.github/workflows/release.yml`): se corre a mano desde **Actions → Release → Run workflow**, eligiendo `patch`, `minor`, `major` o una versión exacta `X.Y.Z`. Verifica que el último CI de push en `main` haya pasado (o espera si sigue corriendo), sube `version` en `addons/forge_agent/plugin.cfg`, commitea "Release vX.Y.Z" en `main` con el tag `vX.Y.Z`, pasa la sección **Unreleased** de [`CHANGELOG.md`](CHANGELOG.md) a la versión nueva y publica un release de GitHub con `forge-agent-vX.Y.Z.zip` y esa sección como notas. El changelog y el release van en inglés: agregá una entrada en **Unreleased** con cada cambio (el release falla si está vacía).
- **AnvilMcp** es el submódulo `addons/anvil_mcp` ([dannroda/anvil-mcp](https://github.com/dannroda/anvil-mcp)), con la librería común en `addons/anvil_mcp/common/`. Se cambia ahí, se prueba acá (el CI corre con el commit del submódulo) y se publica desde ese repo; después el submódulo pasa al commit publicado. ForgeAgent acepta las versiones de AnvilMcp de `ANVIL_VERSIONS` (`addons/forge_agent/anvil_installer.gd`).
- La versión de ForgeAgent está en `addons/forge_agent/plugin.cfg` (la lee el `clientInfo` de ACP); la de AnvilMcp, en su `plugin.cfg` y `common/version.cfg` (el `serverInfo` del MCP).

El tablero de tareas está en `compass/` ([`docs/tareas.md`](docs/tareas.md) es su export).

## Contribuir

Mirá [CONTRIBUTING.md](CONTRIBUTING.md) (en inglés; los issues y pull requests pueden ser en castellano): cómo reportar un bug, armar el repo, correr los tests y mandar un pull request.

## Licencia

[MIT](LICENSE) © Daniel Rodriguez Aires
