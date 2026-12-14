@tool
extends EditorExportPlugin
## Sin AnvilMcp el agente no carga (m13-40), y con él tampoco su export plugin: este, sin dependencias,
## deja afuera addons/forge_agent/ mientras tanto. El nombre ordena antes que el de GDScript (D10).

const DIR := "res://addons/forge_agent/"


func _get_name() -> String:
	return "!ForgeAgentSkipWithoutAnvil"


func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if path.begins_with(DIR):
		skip()
