@tool
extends Node
## m13-40: ForgeAgent necesita AnvilMcp (trae la librería común, en anvil_mcp/common). Si falta, o su
## versión está fuera de ANVIL_VERSIONS, plugin.gd no carga el agente y esto ofrece instalarlo: baja
## anvil-mcp-vX.zip de un release de ANVIL_REPO y copia addons/anvil_mcp/ byte a byte, así godot-manager
## lo adopta sin conflicto. En un proyecto de godot-manager (plugins.json o plugins.lock) con su CLI en el
## PATH, lo instala con la CLI. Sin la librería común a propósito: tiene que andar justo cuando falta.

const ANVIL_REPO := "dannroda/anvil-mcp"
## Versiones de AnvilMcp aceptadas: [mínima, tope sin incluir). En una copia de desarrollo (con el plugin
## de dev) no se miran: ahí los dos plugins van juntos en el mismo checkout.
const ANVIL_VERSIONS: PackedStringArray = ["0.7.0", "0.8.0"]
const PLUGIN_ID := "anvil_mcp"
const ANVIL_DIR := "addons/anvil_mcp/"
const ZIP_PREFIX := "anvil-mcp-v"
const DEV_PLUGIN := "res://addons/godot_agent_dev/plugin.cfg"
const CLI := "godot-manager"
const TIMEOUT_S := 60.0

var _dialog: AcceptDialog


## AnvilMcp está con su librería y en una versión aceptada: se puede cargar el agente.
static func usable(root: String = "res://") -> bool:
	if not FileAccess.file_exists(root.path_join(ANVIL_DIR + "common/version.cfg")):
		return false
	return FileAccess.file_exists(root.path_join(DEV_PLUGIN.trim_prefix("res://"))) or accepts(installed_version(root))


## La versión del plugin.cfg de AnvilMcp, o "" si no está.
static func installed_version(root: String = "res://") -> String:
	for raw: String in FileAccess.get_file_as_string(root.path_join(ANVIL_DIR + "plugin.cfg")).split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("version="):
			return line.trim_prefix("version=").strip_edges().trim_prefix("\"").trim_suffix("\"")
	return ""


static func accepts(version: String) -> bool:
	return not version.is_empty() and compare(version, ANVIL_VERSIONS[0]) >= 0 and compare(version, ANVIL_VERSIONS[1]) < 0


## -1, 0 o 1 entre "X.Y.Z[-pre]": una pre-release va antes que su versión.
static func compare(a: String, b: String) -> int:
	var pa := a.trim_prefix("v").split("-", true, 1)
	var pb := b.trim_prefix("v").split("-", true, 1)
	var na := pa[0].split(".")
	var nb := pb[0].split(".")
	for i in 3:
		var x := na[i].to_int() if i < na.size() else 0
		var y := nb[i].to_int() if i < nb.size() else 0
		if x != y:
			return 1 if x > y else -1
	var pre_a := pa[1] if pa.size() > 1 else ""
	var pre_b := pb[1] if pb.size() > 1 else ""
	if pre_a == pre_b:
		return 0
	if pre_a.is_empty() or pre_b.is_empty():
		return 1 if pre_a.is_empty() else -1
	return 1 if pre_a > pre_b else -1


## El release estable más nuevo de la lista de la API con una versión aceptada y su zip: {version, zip_url} o {}.
static func pick(list: Array) -> Dictionary:
	var best: Dictionary = {}
	for item: Variant in list:
		if not item is Dictionary or bool(item.get("draft", false)) or bool(item.get("prerelease", false)):
			continue
		var version := str(item.get("tag_name", "")).trim_prefix("v")
		if not accepts(version):
			continue
		for asset: Variant in item.get("assets", []):
			var asset_name := str(asset.get("name", "")) if asset is Dictionary else ""
			if asset_name == ZIP_PREFIX + version + ".zip" and (best.is_empty() or compare(version, best.version) > 0):
				best = {"version": version, "zip_url": str(asset.get("browser_download_url", ""))}
	return best


## El proyecto lo maneja godot-manager.
static func managed(root: String = "res://") -> bool:
	return FileAccess.file_exists(root.path_join("plugins.json")) or FileAccess.file_exists(root.path_join("plugins.lock"))


## La CLI de godot-manager en el PATH, o "".
static func cli_path() -> String:
	var windows := OS.get_name() == "Windows"
	for dir: String in OS.get_environment("PATH").split(";" if windows else ":", false):
		var candidate := dir.path_join(CLI + (".exe" if windows else ""))
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


## Copia addons/anvil_mcp/ del zip a `root` tal cual. "" o el error.
static func extract(zip_path: String, root: String) -> String:
	var reader := ZIPReader.new()
	if reader.open(zip_path) != OK:
		return "The downloaded file is not a valid zip."
	var count := 0
	for name: String in reader.get_files():
		if not name.begins_with(ANVIL_DIR) or name.ends_with("/") or ".." in name.split("/") or "\\" in name:
			continue
		var target := root.path_join(name)
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file == null:
			reader.close()
			return "Could not write %s." % target
		file.store_buffer(reader.read_file(name))
		file.close()
		count += 1
	reader.close()
	return "" if count > 0 else "The zip doesn't have %s." % ANVIL_DIR.trim_suffix("/")


## Busca el release y pregunta. Lo llama plugin.gd cuando usable() da false.
func offer() -> void:
	var found := installed_version()
	var why := "is not installed" if found.is_empty() else "%s is installed, and this version needs %s or newer, below %s" % [found, ANVIL_VERSIONS[0], ANVIL_VERSIONS[1]]
	var listing := await _fetch("https://api.github.com/repos/%s/releases?per_page=100" % ANVIL_REPO, "")
	var release: Dictionary = {}
	if listing.error.is_empty():
		var parsed: Variant = JSON.parse_string((listing.body as PackedByteArray).get_string_from_utf8())
		release = pick(parsed if parsed is Array else [])
	if release.is_empty():
		_show(AcceptDialog.new(), "ForgeAgent needs AnvilMcp, its editor tools, and AnvilMcp %s. No compatible release was found (%s): install it from https://github.com/%s/releases and restart the editor." % [why, listing.error if not listing.error.is_empty() else "none in range", ANVIL_REPO])
		return
	var command := "%s -C \"%s\" plugins add github:%s@v%s" % [CLI, ProjectSettings.globalize_path("res://").trim_suffix("/"), ANVIL_REPO, release.version]
	var text := "ForgeAgent needs AnvilMcp, its editor tools, and AnvilMcp %s.\n\nInstall AnvilMcp %s from GitHub? The editor restarts afterwards." % [why, release.version]
	var cli := cli_path() if managed() else ""
	if managed():
		text += "\n\nThis project uses godot-manager: " + ("it will install it with\n%s" % command if not cli.is_empty() else "you can also run\n%s" % command)
	var confirm := ConfirmationDialog.new()
	confirm.ok_button_text = "Install AnvilMcp"
	confirm.confirmed.connect(_install.bind(release, cli))
	_show(confirm, text)


func _install(release: Dictionary, cli: String) -> void:
	var error := ""
	if not cli.is_empty():
		var output: Array = []
		if OS.execute(cli, ["-C", ProjectSettings.globalize_path("res://").trim_suffix("/"), "plugins", "add", "github:%s@v%s" % [ANVIL_REPO, release.version]], output, true) != 0:
			error = "godot-manager failed: %s" % "".join(output).strip_edges()
	else:
		var zip := ProjectSettings.globalize_path("user://anvil_mcp_install.zip")
		var downloaded := await _fetch(str(release.zip_url), zip)
		error = downloaded.error if not downloaded.error.is_empty() else extract(zip, ProjectSettings.globalize_path("res://"))
		DirAccess.remove_absolute(zip)
	if not error.is_empty():
		_show(AcceptDialog.new(), "Could not install AnvilMcp %s: %s" % [release.version, error])
		return
	EditorInterface.get_resource_filesystem().scan()
	await EditorInterface.get_resource_filesystem().filesystem_changed
	EditorInterface.set_plugin_enabled(PLUGIN_ID, true)
	EditorInterface.restart_editor(true)


func _show(dialog: AcceptDialog, text: String) -> void:
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	_dialog = dialog
	dialog.title = "ForgeAgent"
	dialog.dialog_text = text
	dialog.dialog_autowrap = true
	dialog.min_size = Vector2i(520, 0)
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered()


## `{body, error}`. Con `to_file`, la respuesta va a ese archivo.
func _fetch(url: String, to_file: String) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = TIMEOUT_S
	http.download_file = to_file
	add_child(http)
	var result: Array = [HTTPRequest.RESULT_CANT_CONNECT, 0, [], PackedByteArray()]
	if http.request(url, PackedStringArray(["User-Agent: forge-agent", "Accept: application/vnd.github+json"])) == OK:
		result = await http.request_completed
	http.queue_free()
	if int(result[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"body": PackedByteArray(), "error": "No connection to GitHub (%d)." % int(result[0])}
	if int(result[1]) != 200:
		return {"body": PackedByteArray(), "error": "GitHub answered %d." % int(result[1])}
	return {"body": result[3], "error": ""}
