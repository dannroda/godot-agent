@tool
extends RefCounted
## Almacén local de API keys fuera del proyecto y fuera de EditorSettings.
## Guarda una clave por archivo bajo `<editor_data_dir>/godot_agent/secrets/<NOMBRE>.key`
## con permisos restringidos al usuario (0600/0700 en Unix), para que nunca se filtre por git
## ni salga al exportar ajustes. Los perfiles referencian las claves como `secret:<NOMBRE>`.

const AcpRegistry := preload("res://addons/forge_anvil_common/core/acp_registry.gd")
const AtomicFile := preload("atomic_file.gd")

const REF_PREFIX := "secret:"
const NAME_PATTERN := "^[A-Za-z_][A-Za-z0-9_]*$"

## Solo para tests: redirige la carpeta de secretos a un directorio temporal.
static var root_override: String = ""

static var _name_regex := RegEx.create_from_string(NAME_PATTERN)


static func is_ref(value: String) -> bool:
	return value.begins_with(REF_PREFIX) and is_valid_name(value.substr(REF_PREFIX.length()))


static func ref_name(value: String) -> String:
	return value.substr(REF_PREFIX.length()) if is_ref(value) else ""


static func make_ref(name: String) -> String:
	var clean := name.strip_edges()
	return REF_PREFIX + clean if is_valid_name(clean) else ""


static func is_valid_name(name: String) -> bool:
	var clean := name.strip_edges()
	return not clean.is_empty() and _name_regex.search(clean) != null


static func secrets_dir() -> String:
	if not root_override.is_empty():
		return root_override
	return AcpRegistry.editor_data_dir().path_join("godot_agent/secrets")


static func secret_path(name: String) -> String:
	var clean := name.strip_edges()
	if not is_valid_name(clean):
		return ""
	return secrets_dir().path_join(clean + ".key")


static func has_secret(name: String) -> bool:
	var path := secret_path(name)
	return not path.is_empty() and FileAccess.file_exists(path) and not get_secret(name).is_empty()


static func get_secret(name: String) -> String:
	var path := secret_path(name)
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path).strip_edges()


static func save_secret(name: String, value: String) -> Error:
	var clean_name := name.strip_edges()
	var clean_value := value.strip_edges()
	if not is_valid_name(clean_name) or clean_value.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := secrets_dir()
	var mk := DirAccess.make_dir_recursive_absolute(dir)
	if mk != OK:
		return mk
	_harden_unix_dir(dir)
	var path := secret_path(clean_name)
	var err := AtomicFile.write_text(path, clean_value + "\n")
	if err != OK:
		return err
	_harden_unix_file(path)
	return OK


static func delete_secret(name: String) -> Error:
	var path := secret_path(name)
	if path.is_empty() or not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(path)


static func _is_unix() -> bool:
	return OS.get_name() in ["Linux", "macOS", "FreeBSD", "NetBSD", "OpenBSD", "BSD"]


static func _harden_unix_file(path: String) -> void:
	if _is_unix():
		FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)


static func _harden_unix_dir(dir: String) -> void:
	if _is_unix():
		FileAccess.set_unix_permissions(dir, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER | FileAccess.UNIX_EXECUTE_OWNER)
