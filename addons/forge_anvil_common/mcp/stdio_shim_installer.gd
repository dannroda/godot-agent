@tool
extends RefCounted
## Prepara el shim stdio → HTTP (spec §4.3) como un .pck propio en el directorio de datos del editor
## (m13-37). Corre con --main-pack: no carga autoloads ni scripts de ningún proyecto, y conserva el
## directorio de trabajo del agente, de donde saca el proyecto (con --path, Godot se muda a la carpeta
## del proyecto del shim). Uno por versión menor de Godot, compartido por todos los proyectos: la misma
## entrada mcpServers sirve en cualquiera.

const AcpRegistry := preload("../core/acp_registry.gd")

const SHIM_SOURCE := "res://addons/forge_anvil_common/mcp/mcp_stdio_shim.gd"
const SHIM_DIR := "godot_agent/mcp_shim"
## La carpeta de antes (por proyecto, con --path): se mantiene al día si existe, así las configs que la
## nombran también encuentran el editor solas.
const LEGACY_DIR := "user://godot_agent_mcp_shim"
const LEGACY_PROJECT_FILE := """config_version=5

[application]

config/name="godot_agent_mcp_shim"
run/flush_stdout_on_print=true
"""
## Los ajustes del .pck. Sin un project.binary adentro, Godot carga el project.godot del directorio de
## trabajo, y con él los autoloads del proyecto del agente.
const SETTINGS := {"application/config/name": "godot_agent_mcp_shim", "application/run/flush_stdout_on_print": true}


## Entrada `mcpServers` de tipo stdio para session/new, o {} si no se pudo preparar.
static func server_entry(name: String, url: String, token: String) -> Dictionary:
	var args := shim_args()
	if args.is_empty():
		return {}
	return {
		"name": name,
		"command": OS.get_executable_path(),
		"args": Array(args),
		"env": [
			{"name": "GODOT_AGENT_MCP_URL", "value": url},
			{"name": "GODOT_AGENT_MCP_TOKEN", "value": token},
		],
	}


## Los argumentos de Godot que corren el shim, o [] si no se pudo preparar.
static func shim_args() -> PackedStringArray:
	var pack := ensure_installed()
	if pack.is_empty():
		return []
	return ["--headless", "--no-header", "--main-pack", pack, "--script", "res://mcp_stdio_shim.gd"]


## Deja el .pck al día y devuelve su ruta absoluta, o "". Un addon más viejo no pisa un shim más nuevo
## (REVISION del shim): dos proyectos con versiones distintas del addon comparten el archivo.
static func ensure_installed() -> String:
	var source := FileAccess.get_file_as_string(SHIM_SOURCE)
	if source.is_empty():
		return ""
	_refresh_legacy(source)
	var version := Engine.get_version_info()
	var dir := AcpRegistry.editor_data_dir().path_join(SHIM_DIR)
	var pack := dir.path_join("shim-%d.%d.pck" % [version.major, version.minor])
	var stamp_path := pack.get_basename() + ".txt"
	var stamp := "%d %s" % [revision_of(source), source.md5_text()]
	var installed := FileAccess.get_file_as_string(stamp_path) if FileAccess.file_exists(pack) else ""
	if installed == stamp or (not installed.is_empty() and installed.get_slice(" ", 0).to_int() > revision_of(source)):
		return pack
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	var script_path := dir.path_join("mcp_stdio_shim.gd.tmp")
	var binary_path := dir.path_join("project.binary.tmp")
	var partial := pack + ".tmp"
	var packer := PCKPacker.new()
	var ok := _write(script_path, source.to_utf8_buffer()) and _write(binary_path, settings_binary(SETTINGS)) \
			and packer.pck_start(partial) == OK and packer.add_file("res://project.binary", binary_path) == OK \
			and packer.add_file("res://mcp_stdio_shim.gd", script_path) == OK and packer.flush() == OK
	DirAccess.remove_absolute(script_path)
	DirAccess.remove_absolute(binary_path)
	# En Windows no se puede reemplazar un .pck que un shim tiene abierto: queda el que había.
	if not ok or DirAccess.rename_absolute(partial, pack) != OK:
		DirAccess.remove_absolute(partial)
		return pack if FileAccess.file_exists(pack) else ""
	_write(stamp_path, stamp.to_utf8_buffer())
	return pack


## `const REVISION := N` del código del shim (0 si no está).
static func revision_of(source: String) -> int:
	var found := RegEx.create_from_string("(?m)^const REVISION := (\\d+)").search(source)
	return found.get_string(1).to_int() if found else 0


## Un project.binary (lo que el export guarda en vez de project.godot): "ECFG", la cantidad y cada
## clave con su valor, como ProjectSettings::_save_settings_binary.
static func settings_binary(settings: Dictionary) -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	out.put_data("ECFG".to_ascii_buffer())
	out.put_32(settings.size())
	for key: String in settings:
		var name := key.to_utf8_buffer()
		out.put_32(name.size())
		out.put_data(name)
		var value := var_to_bytes(settings[key])
		out.put_32(value.size())
		out.put_data(value)
	return out.data_array


static func _refresh_legacy(source: String) -> void:
	var dir := ProjectSettings.globalize_path(LEGACY_DIR)
	if DirAccess.dir_exists_absolute(dir):
		_write_if_changed(dir.path_join("project.godot"), LEGACY_PROJECT_FILE)
		_write_if_changed(dir.path_join("mcp_stdio_shim.gd"), source)


static func _write_if_changed(path: String, text: String) -> void:
	if not FileAccess.file_exists(path) or FileAccess.get_file_as_string(path) != text:
		_write(path, text.to_utf8_buffer())


static func _write(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	file.close()
	return true
