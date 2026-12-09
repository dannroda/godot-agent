@tool
extends RefCounted
## Versión de los addons: una sola fuente, `version` en version.cfg de la librería común (la actualiza
## el workflow de release junto con los plugin.cfg de ForgeAgent y AnvilMcp, que van con la misma). La usan el
## clientInfo de ACP y el serverInfo del MCP.

const I18n := preload("i18n.gd")

const PLUGIN_CFG := "res://addons/forge_anvil_common/version.cfg"

static var _version: String = ""


static func version() -> String:
	if _version.is_empty():
		var config := ConfigFile.new()
		_version = str(config.get_value("plugin", "version", "0.0.0")) if config.load(PLUGIN_CFG) == OK else "0.0.0"
	return _version


## "" si el plugin de `plugin_cfg` tiene la versión de la librería común; si no, el aviso. Pasa al
## instalar a mano el zip de una versión sobre el otro plugin de otra: la librería es una sola.
static func mismatch(plugin_name: String, plugin_cfg: String) -> String:
	var config := ConfigFile.new()
	if config.load(plugin_cfg) != OK:
		return ""
	var own := str(config.get_value("plugin", "version", ""))
	if own == version():
		return ""
	return I18n.t("%s %s runs with addons/forge_anvil_common %s, which doesn't match: install ForgeAgent and AnvilMcp from the same release (both zips bring the library).") % [plugin_name, own, version()]


## Lo de mismatch, en Output y con `toast` (el aviso del editor lo pasa el plugin: la app aparte también
## carga este archivo y no tiene clases del editor).
static func warn_if_mismatched(plugin_name: String, plugin_cfg: String, toast: Callable) -> void:
	var problem := mismatch(plugin_name, plugin_cfg)
	if not problem.is_empty():
		push_warning(problem)
		toast.call(problem)
