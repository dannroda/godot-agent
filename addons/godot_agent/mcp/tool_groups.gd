@tool
extends RefCounted
## Grupos de permiso de las tools del server MCP. Son del server y no del cliente: la política que
## decide sobre ellos (PermissionPolicy, o la del propio server) los toma de acá.

const GROUP_READ := "read"
const GROUP_DIAGNOSTICS := "diagnostics"
const GROUP_EDIT_SCENE := "edit_scene"
const GROUP_EDIT_FILES := "edit_files"
const GROUP_RUN := "run"
const GROUP_SHELL := "shell"
const GROUP_PROJECT := "project"
## Instalar assets del Asset Store (m7-39): código de terceros en el proyecto, siempre se pregunta.
const GROUP_ADDONS := "addons"
## Las tools propias del proyecto (m11-46): código del proyecto que corre en el editor. La aprobación
## por máquina es sobre ese código; este grupo, sobre cada llamada.
const GROUP_PROJECT_TOOLS := "project_tools"
## restart_editor (m11-71): reiniciar el editor pregunta siempre, en todos los modos que pueden actuar.
const GROUP_RESTART := "restart_editor"

## Las tools que registró el server (las anota ToolRegistry.register): `agy acp` las nombra
## `mcp_godot_<tool>` sin _meta, y solo el nombre de una tool propia las separa de las de un
## server de terceros `godot_<algo>`, que tienen el mismo prefijo.
static var godot_tool_names: Dictionary = {"methods": true, "run": true}
