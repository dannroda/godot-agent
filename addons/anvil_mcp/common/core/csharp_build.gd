@tool
extends RefCounted
## Compilar el C# del proyecto con `dotnet build` (m14-07): lo que para GDScript hace el checker de
## scripts. Los errores salen como `ruta(línea,col): error CS0103: mensaje [proyecto.csproj]`.

const CommandResolver := preload("../transport/command_resolver.gd")
const TurnChecks := preload("turn_checks.gd")

const BUILD_TIMEOUT_S := 180.0


## El `.csproj` de la raíz del proyecto (el que crea «Crear solución de C#»), o "".
static func find_project(project_dir: String) -> String:
	for file: String in DirAccess.get_files_at(project_dir):
		if file.get_extension() == "csproj":
			return project_dir.path_join(file)
	return ""


## Compila `csproj` y devuelve `{error, results: {res_path: {ok, errors: ["line N: CSxxxx mensaje"]}}}`
## (solo los archivos con problemas; los warnings no cuentan como error).
static func build(csproj: String) -> Dictionary:
	var dotnet := CommandResolver.resolve("dotnet")
	if dotnet.is_empty():
		return {"error": "The .NET SDK (dotnet) is not installed or not on the PATH: C# scripts can't be checked.", "results": {}}
	# En inglés: el agente lee los mensajes del compilador.
	var env := {"DOTNET_CLI_UI_LANGUAGE": "en", "DOTNET_NOLOGO": "1", "DOTNET_CLI_TELEMETRY_OPTOUT": "1"}
	var ran: Dictionary = await TurnChecks.run_process({"program": dotnet, "args": PackedStringArray(["build", csproj, "-nologo", "-v", "q", "-clp:NoSummary"])}, BUILD_TIMEOUT_S, env)
	if not ran.launched:
		return {"error": str(ran.output), "results": {}}
	if ran.timed_out:
		return {"error": "dotnet build did not finish within %d s." % int(BUILD_TIMEOUT_S), "results": {}}
	var lines: PackedStringArray = ran.lines
	var results := parse_build_output(lines)
	if int(ran.code) != 0 and results.is_empty():
		return {"error": "dotnet build failed without file errors:\n%s" % "\n".join(lines.slice(-10)), "results": {}}
	return {"error": "", "results": results}


## Las líneas de error de MSBuild → `{res_path: {ok: false, errors: [...]}}`. Las rutas fuera del
## proyecto quedan absolutas.
static func parse_build_output(lines: PackedStringArray) -> Dictionary:
	var pattern := RegEx.create_from_string("^(.+?)\\((\\d+),(\\d+)\\): error (\\w+): (.*?)(?: \\[[^\\]]*\\])?$")
	var results: Dictionary = {}
	for raw: String in lines:
		var found := pattern.search(raw.strip_edges())
		if found == null:
			continue
		var path := ProjectSettings.localize_path(found.get_string(1))
		if not results.has(path):
			results[path] = {"ok": false, "errors": []}
		var entry := "line %s: %s %s" % [found.get_string(2), found.get_string(4), found.get_string(5)]
		if not entry in results[path].errors:
			results[path].errors.append(entry)
	return results
