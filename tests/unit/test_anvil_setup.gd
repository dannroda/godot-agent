extends "test_case.gd"
## Registro automático del server MCP `godot` en agentes y diagnóstico (Doctor).

const AnvilSetup := preload("res://addons/anvil_mcp/editor/anvil_setup.gd")

const SAMPLE_ENTRY := {"command": "/usr/bin/godot", "args": ["--headless", "--no-header", "--main-pack", "/tmp/shim.pck", "--script", "res://mcp_stdio_shim.gd"]}


func _make_tmp_home(tag: String) -> String:
	var dir := ProjectSettings.globalize_path("user://test_anvil_setup_%s_%d" % [tag, Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


func _rm_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file: String in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in dir.get_directories():
		_rm_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


func test_install_and_inspect_json_and_opencode_preserves_siblings() -> void:
	var home := _make_tmp_home("json")
	var targets := AnvilSetup.agent_targets(home, {"HOME": home, "XDG_CONFIG_HOME": home.path_join(".config")})
	var by_id := {}
	for t: Dictionary in targets:
		by_id[t.id] = t

	# Claude Code: preserva servidores hermanos.
	var claude: Dictionary = by_id["claude"]
	var f := FileAccess.open(str(claude.path), FileAccess.WRITE)
	f.store_string(JSON.stringify({"theme": "dark", "mcpServers": {"other": {"command": "foo", "args": []}}}))
	f.close()
	assert_eq(AnvilSetup.inspect_agent(claude, SAMPLE_ENTRY).status, AnvilSetup.STATUS_MISSING, "falta godot antes de instalar")
	var res := AnvilSetup.install_agent(claude, SAMPLE_ENTRY)
	assert_true(bool(res.ok), "instala en Claude Code")
	assert_eq(AnvilSetup.inspect_agent(claude, SAMPLE_ENTRY).status, AnvilSetup.STATUS_OK, "inspecciona OK tras instalar")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(claude.path)))
	assert_eq(str(saved.get("theme")), "dark", "preserva claves de nivel superior")
	assert_true((saved.mcpServers as Dictionary).has("other"), "preserva otros servidores MCP")

	# OpenCode: usa clave `mcp` con `type: local` y `command: [cmd, ...args]`.
	var opencode: Dictionary = by_id["opencode"]
	assert_true(bool(AnvilSetup.install_agent(opencode, SAMPLE_ENTRY).ok), "instala en OpenCode")
	assert_eq(AnvilSetup.inspect_agent(opencode, SAMPLE_ENTRY).status, AnvilSetup.STATUS_OK, "OpenCode inspecciona OK")

	# JSON corrupto: no sobrescribe.
	var agy: Dictionary = by_id["agy"]
	DirAccess.make_dir_recursive_absolute(str(agy.path).get_base_dir())
	var bad := FileAccess.open(str(agy.path), FileAccess.WRITE)
	bad.store_string("{not json")
	bad.close()
	assert_eq(AnvilSetup.inspect_agent(agy, SAMPLE_ENTRY).status, AnvilSetup.STATUS_PARSE_ERROR, "detecta JSON inválido")
	assert_false(bool(AnvilSetup.install_agent(agy, SAMPLE_ENTRY).ok), "se niega a pisar JSON inválido")
	_rm_tree(home)


func test_install_and_update_codex_toml() -> void:
	var home := _make_tmp_home("codex")
	var targets := AnvilSetup.agent_targets(home, {"HOME": home, "CODEX_HOME": home.path_join(".codex")})
	var codex: Dictionary = targets.filter(func(t: Dictionary) -> bool: return t.id == "codex")[0]
	DirAccess.make_dir_recursive_absolute(str(codex.path).get_base_dir())
	var f := FileAccess.open(str(codex.path), FileAccess.WRITE)
	f.store_string("model = \"gpt-5.4\"\n\n[mcp_servers.other]\ncommand = \"other\"\n")
	f.close()
	assert_eq(AnvilSetup.inspect_agent(codex, SAMPLE_ENTRY).status, AnvilSetup.STATUS_MISSING, "falta godot en config.toml")
	assert_true(bool(AnvilSetup.install_agent(codex, SAMPLE_ENTRY).ok), "agrega bloque TOML de godot")
	assert_eq(AnvilSetup.inspect_agent(codex, SAMPLE_ENTRY).status, AnvilSetup.STATUS_OK, "TOML inspecciona OK")
	var content := FileAccess.get_file_as_string(str(codex.path))
	assert_true(content.contains("[mcp_servers.other]"), "preserva otros bloques TOML")
	# Actualización reemplaza solo la sección de godot.
	var newer := {"command": "/opt/godot48", "args": ["--headless"]}
	assert_eq(AnvilSetup.inspect_agent(codex, newer).status, AnvilSetup.STATUS_OUTDATED, "detecta bloque desactualizado")
	assert_true(bool(AnvilSetup.install_agent(codex, newer).ok), "actualiza bloque TOML")
	assert_eq(AnvilSetup.inspect_agent(codex, newer).status, AnvilSetup.STATUS_OK, "bloque actualizado queda OK")
	_rm_tree(home)


func test_diagnose_reports_chain() -> void:
	var home := _make_tmp_home("doctor")
	var checks := AnvilSetup.diagnose({"listening": true, "url": "http://127.0.0.1:9999/mcp", "editor_record": "", "connection_path": ""}, SAMPLE_ENTRY, home, {"HOME": home})
	assert_true(checks.size() >= 4, "Doctor devuelve checks base de la cadena")
	assert_true(bool(checks[0].ok), "check de servidor escuchando OK")
	assert_true(bool(checks[1].ok), "check de puente stdio OK")
	assert_false(bool(checks[2].ok), "check de editor sin registrar falla")
	_rm_tree(home)
