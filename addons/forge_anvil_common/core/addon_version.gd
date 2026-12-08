@tool
extends RefCounted
## Versión de los addons: una sola fuente, `version` en version.cfg de la librería común (la actualiza
## el workflow de release junto con los plugin.cfg de ForgeAgent y AnvilMcp, que van con la misma). La usan el
## clientInfo de ACP y el serverInfo del MCP.

const PLUGIN_CFG := "res://addons/forge_anvil_common/version.cfg"

static var _version: String = ""


static func version() -> String:
	if _version.is_empty():
		var config := ConfigFile.new()
		_version = str(config.get_value("plugin", "version", "0.0.0")) if config.load(PLUGIN_CFG) == OK else "0.0.0"
	return _version
