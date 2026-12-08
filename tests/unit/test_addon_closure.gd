extends "test_case.gd"
## m13-33: ForgeAgent (godot_agent), AnvilMcp y la librería común no se cargan entre sí. Cada uno solo
## referencia su carpeta y la librería común; la librería, solo a sí misma. Así cada zip anda solo.

const DEPENDS := {
	"res://addons/godot_agent/": ["res://addons/forge_anvil_common/"],
	"res://addons/anvil_mcp/": ["res://addons/forge_anvil_common/"],
	"res://addons/forge_anvil_common/": [],
}
## Las tools de proyecto viejas extienden el script de ForgeAgent; él extiende el de AnvilMcp.
const ALLOWED := {"res://addons/godot_agent/api/agent_tool.gd": "res://addons/anvil_mcp/api/agent_tool.gd"}
const REFERENCE := "(?:preload|load|extends)\\(?\\s*\"([^\"]+)\"\\s*\\)?|\\[ext_resource[^\\]]*path=\"([^\"]+)\""


func test_addons_only_reference_themselves_and_the_common_library() -> void:
	var reference := RegEx.create_from_string(REFERENCE)
	var crossings: PackedStringArray = []
	var checked := 0
	for root: String in DEPENDS:
		var paths: PackedStringArray = []
		_collect(root.trim_suffix("/"), paths)
		for path: String in paths:
			checked += 1
			for found: RegExMatch in reference.search_all(FileAccess.get_file_as_string(path)):
				var target := found.get_string(1) if not found.get_string(1).is_empty() else found.get_string(2)
				if not target.begins_with("res://"):
					target = path.get_base_dir().path_join(target).simplify_path()
				if not target.begins_with("res://addons/") or target.begins_with(root) or ALLOWED.get(path, "") == target:
					continue
				if not Array(DEPENDS[root]).any(func(dep: String) -> bool: return target.begins_with(dep)):
					crossings.append("%s -> %s" % [path, target])
	assert_true(checked > 300, "recorrió los tres addons (%d archivos)" % checked)
	assert_eq(crossings, PackedStringArray(), "referencias que cruzan de un addon a otro")


func _collect(dir_path: String, out: PackedStringArray) -> void:
	for file: String in DirAccess.get_files_at(dir_path):
		if file.get_extension() in ["gd", "tscn", "tres"]:
			out.append(dir_path.path_join(file))
	for sub: String in DirAccess.get_directories_at(dir_path):
		_collect(dir_path.path_join(sub), out)
