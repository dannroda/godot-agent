@tool
extends RefCounted
## Versiones de los addons. version(): la de la librería común (version.cfg), que es la de AnvilMcp: la
## usa el serverInfo del MCP. agent_version(): la de ForgeAgent, que desde la separación (m13-41) sale en
## su propio repo con su propia versión: la usan el clientInfo de ACP y el updater del agente.

const I18n := preload("i18n.gd")

const PLUGIN_CFG := "res://addons/anvil_mcp/common/version.cfg"
const AGENT_CFG := "res://addons/forge_agent/plugin.cfg"

static var _version: String = ""
static var _agent_version: String = ""


static func version() -> String:
	if _version.is_empty():
		var config := ConfigFile.new()
		_version = str(config.get_value("plugin", "version", "0.0.0")) if config.load(PLUGIN_CFG) == OK else "0.0.0"
	return _version


static func agent_version() -> String:
	if _agent_version.is_empty():
		var config := ConfigFile.new()
		_agent_version = str(config.get_value("plugin", "version", "0.0.0")) if config.load(AGENT_CFG) == OK else "0.0.0"
	return _agent_version


## "" si el plugin de `plugin_cfg` (AnvilMcp) tiene la versión de la librería común; si no, el aviso.
## Pasa si una instalación a mano mezcla archivos de dos versiones.
static func mismatch(plugin_name: String, plugin_cfg: String) -> String:
	var config := ConfigFile.new()
	if config.load(plugin_cfg) != OK:
		return ""
	var own := str(config.get_value("plugin", "version", ""))
	if own == version():
		return ""
	return I18n.t("%s %s runs with addons/anvil_mcp/common %s, which doesn't match: reinstall AnvilMcp from one of its releases (the library comes inside it).") % [plugin_name, own, version()]


## Lo de mismatch, en Output y con `toast` (el aviso del editor lo pasa el plugin: la app aparte también
## carga este archivo y no tiene clases del editor).
static func warn_if_mismatched(plugin_name: String, plugin_cfg: String, toast: Callable) -> void:
	var problem := mismatch(plugin_name, plugin_cfg)
	if not problem.is_empty():
		push_warning(problem)
		toast.call(problem)
