extends "test_case.gd"
## McpServer por HTTP real en 127.0.0.1 (spec §5).

const McpServer := preload("res://addons/anvil_mcp/common/mcp/mcp_server.gd")
const ToolRegistry := preload("res://addons/anvil_mcp/mcp/tool_registry.gd")
const McpTool := preload("res://addons/anvil_mcp/common/mcp/mcp_tool.gd")
const StdioShimInstaller := preload("res://addons/anvil_mcp/common/mcp/stdio_shim_installer.gd")
const AgentProcess := preload("res://addons/anvil_mcp/common/transport/agent_process.gd")
const TIMEOUT_MS := 5000

var _server: McpServer


func _start() -> McpServer:
	var registry := ToolRegistry.new()
	registry.register(McpTool.create("sum", "read", "Suma", {"a": {"type": "number"}, "b": {"type": "number"}}, ["a", "b"],
		func(args: Dictionary) -> String: return str(int(args.a + args.b))))
	_server = McpServer.new()
	_server.registry = registry
	(Engine.get_main_loop() as SceneTree).root.add_child(_server)
	_server.start(0)
	return _server


func _stop() -> void:
	_server.stop()
	_server.queue_free()


## Devuelve {status, headers (minúscula), body}.
func _request(method: int, path: String, body: String, headers: PackedStringArray) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var client := HTTPClient.new()
	client.connect_to_host(McpServer.HOST, _server.port())
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING] and Time.get_ticks_msec() < deadline:
		client.poll()
		await tree.process_frame
	client.request(method, path, headers, body)
	while client.get_status() == HTTPClient.STATUS_REQUESTING and Time.get_ticks_msec() < deadline:
		client.poll()
		await tree.process_frame
	if not client.has_response():
		return {"status": 0, "headers": {}, "body": ""}
	# Antes del cuerpo: un stream SSE (m11-47) termina cerrando la conexión, y HTTPClient desconectado
	# ya no da el código ni los headers.
	var response_headers: Dictionary = {}
	var raw_headers := client.get_response_headers_as_dictionary()
	for key: String in raw_headers:
		response_headers[key.to_lower()] = raw_headers[key]
	var status := client.get_response_code()
	var data := PackedByteArray()
	while client.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < deadline:
		client.poll()
		data.append_array(client.read_response_body_chunk())
		await tree.process_frame
	client.close()
	return {"status": status, "headers": response_headers, "body": data.get_string_from_utf8()}


func _auth(extra: PackedStringArray = []) -> PackedStringArray:
	var headers: PackedStringArray = ["Content-Type: application/json", "Authorization: Bearer " + _server.token]
	headers.append_array(extra)
	return headers


func _rpc(id: Variant, method: String, params: Dictionary = {}) -> String:
	var message := {"jsonrpc": "2.0", "method": method, "params": params}
	if id != null:
		message["id"] = id
	return JSON.stringify(message)


func test_http_errors() -> void:
	_start()
	assert_true(_server.port() > 0, "puerto aleatorio")
	assert_eq(_server.http_server_entry().url, "http://127.0.0.1:%d/mcp" % _server.port(), "url de la entrada http")
	var no_token: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "ping"), ["Content-Type: application/json"])
	assert_eq(no_token.status, 401, "sin token → 401")
	var bad_token: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "ping"), ["Authorization: Bearer x"])
	assert_eq(bad_token.status, 401, "token incorrecto → 401")
	var wrong_path: Dictionary = await _request(HTTPClient.METHOD_POST, "/otra", _rpc(1, "ping"), _auth())
	assert_eq(wrong_path.status, 404, "ruta → 404")
	var get_stream: Dictionary = await _request(HTTPClient.METHOD_GET, "/mcp", "", _auth())
	assert_eq(get_stream.status, 405, "GET → 405")
	var origin: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "ping"), _auth(["Origin: http://evil.example"]))
	assert_eq(origin.status, 403, "Origin externo → 403")
	var local_origin: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "ping"), _auth(["Origin: http://localhost:3000"]))
	assert_eq(local_origin.status, 200, "Origin local → 200")
	var bad_json: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", "{", _auth())
	assert_eq(bad_json.status, 400, "JSON inválido → 400")
	var unknown_session: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "ping"), _auth(["Mcp-Session-Id: nada"]))
	assert_eq(unknown_session.status, 404, "sesión desconocida → 404")
	_stop()


## Varias sesiones (m7-44): cada una con su token, y la tool sabe de cuál viene.
func test_session_tokens() -> void:
	_start()
	var callers: Array[String] = []
	_server.registry.register(McpTool.create("who", "read", "Quién llama", {}, [], func(_args: Dictionary) -> String:
		callers.append(_server.registry.current_caller)
		return "ok"))
	var second := _server.session_token("s2")
	assert_eq(_server.session_token("s2"), second, "el mismo token para la misma sesión")
	assert_true(second != _server.token, "distinto del principal")
	assert_eq(_server.http_server_entry(second).headers[0].value, "Bearer " + second, "entrada http con su token")
	await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "tools/call", {"name": "who"}), _auth())
	await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(2, "tools/call", {"name": "who"}), ["Content-Type: application/json", "Authorization: Bearer " + second])
	assert_eq(callers, ["", "s2"] as Array[String], "la tool ve la sesión de cada token")
	_server.remove_session_token("s2")
	var revoked: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(3, "ping"), ["Content-Type: application/json", "Authorization: Bearer " + second])
	assert_eq(revoked.status, 401, "al cerrar la sesión su token deja de valer")
	_stop()


func test_mcp_flow() -> void:
	_start()
	var init: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(1, "initialize", {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}}), _auth())
	assert_eq(init.status, 200, "initialize → 200")
	var session_id := str(init.headers.get("mcp-session-id", ""))
	assert_false(session_id.is_empty(), "Mcp-Session-Id")
	var result: Dictionary = JSON.parse_string(init.body).result
	assert_eq(result.protocolVersion, "2025-03-26", "versión pedida")
	assert_eq(result.serverInfo.name, "godot", "serverInfo")
	var session := PackedStringArray(["Mcp-Session-Id: " + session_id])
	var notification: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(null, "notifications/initialized"), _auth(session))
	assert_eq(notification.status, 202, "notificación → 202")
	var list: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(2, "tools/list"), _auth(session))
	assert_eq(JSON.parse_string(list.body).result.tools[0].name, "sum", "tools/list")
	var call: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(3, "tools/call", {"name": "sum", "arguments": {"a": 2, "b": 3}}), _auth(session))
	var call_result: Dictionary = JSON.parse_string(call.body)
	assert_eq(call_result.id, 3.0, "id de la respuesta")
	assert_eq(call_result.result.content[0].text, "5", "tools/call")
	var seen := _server.diagnostics_of("")
	assert_true(seen.server_listening and seen.agent_connected and seen.client == "test" and seen.tool_calls == 1 and seen.tool_errors == 0, "informe de diagnóstico (m11-80): cliente y llamadas de la sesión · %s" % [seen])
	assert_false(_server.diagnostics_of("s2").agent_connected, "otra sesión no se conectó")
	var unknown_tool: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(4, "tools/call", {"name": "nada"}), _auth(session))
	assert_eq(JSON.parse_string(unknown_tool.body).error.code, -32602.0, "tool desconocida → -32602")
	var unknown_method: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(5, "resources/list"), _auth(session))
	assert_eq(JSON.parse_string(unknown_method.body).error.code, -32601.0, "método desconocido → -32601")
	var old_version: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(6, "initialize", {"protocolVersion": "1999-01-01"}), _auth())
	assert_eq(JSON.parse_string(old_version.body).result.protocolVersion, McpServer.PROTOCOL_VERSIONS[0], "versión desconocida → la última")
	_stop()


func test_keep_alive_pipelining() -> void:
	_start()
	var peer := StreamPeerTCP.new()
	peer.connect_to_host(McpServer.HOST, _server.port())
	var tree := Engine.get_main_loop() as SceneTree
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		peer.poll()
		await tree.process_frame
	var one := _rpc(1, "ping")
	var two := _rpc(2, "ping")
	var raw := ""
	for body: String in [one, two]:
		raw += "POST /mcp HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\nContent-Length: %d\r\n\r\n%s" % [_server.token, body.length(), body]
	peer.put_data(raw.to_utf8_buffer())
	var received := ""
	while received.count("HTTP/1.1 200") < 2 and Time.get_ticks_msec() < deadline:
		peer.poll()
		var available := peer.get_available_bytes()
		if available > 0:
			received += (peer.get_data(available)[1] as PackedByteArray).get_string_from_utf8()
		await tree.process_frame
	assert_eq(received.count("HTTP/1.1 200"), 2, "dos respuestas en la misma conexión")
	assert_true(received.find("\"id\":1") < received.find("\"id\":2"), "en orden")
	peer.disconnect_from_host()
	_stop()


## m11-47: un tools/call largo de un cliente que acepta SSE y manda progressToken se responde como stream, con
## notifications/progress con su progressToken y la respuesta al final; uno corto, como JSON.
func test_long_call_streams_progress() -> void:
	_start()
	_server.stream_after_ms = 100
	_server.progress_every_ms = 150
	var tree := Engine.get_main_loop() as SceneTree
	_server.registry.register(McpTool.create("slow", "run", "Tarda", {}, [], func(_args: Dictionary) -> String:
		await tree.create_timer(0.6).timeout
		return "slow done"))
	var sse := PackedStringArray(["Accept: application/json, text/event-stream"])
	var call := {"name": "slow", "arguments": {}, "_meta": {"progressToken": "tok-1"}}
	var streamed: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(7, "tools/call", call), _auth(sse))
	assert_eq(streamed.status, 200, "200")
	assert_true(str(streamed.headers.get("content-type", "")).begins_with("text/event-stream"), "event stream · %s" % streamed.headers)
	var events := _sse_data(streamed.body)
	assert_true(events.size() >= 3, "al menos dos progresos y la respuesta · %s" % streamed.body)
	var progress: Array = events.filter(func(event: Dictionary) -> bool: return event.get("method") == "notifications/progress")
	assert_true(progress.size() >= 2, "progresos")
	assert_eq(progress[0].params.progressToken, "tok-1", "con el token del cliente")
	assert_true(progress[1].params.progress > progress[0].params.progress, "progress sube")
	assert_true(str(progress[0].params.message).contains("godot.slow still running"), "mensaje")
	assert_eq([events[-1].id, events[-1].result.content[0].text], [7.0, "slow done"], "la respuesta es el último evento")
	# Sin token no hay progreso que mandar: JSON común, aunque acepte SSE.
	var anonymous: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(8, "tools/call", {"name": "slow", "arguments": {}}), _auth(sse))
	assert_eq([str(anonymous.headers.get("content-type", "")), JSON.parse_string(anonymous.body).result.content[0].text], ["application/json", "slow done"], "sin token → JSON")
	# Corta, o sin Accept de SSE: JSON común.
	var quick: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(9, "tools/call", {"name": "sum", "arguments": {"a": 1, "b": 1}, "_meta": {"progressToken": 3}}), _auth(sse))
	assert_eq([str(quick.headers.get("content-type", "")), JSON.parse_string(quick.body).result.content[0].text], ["application/json", "2"], "corta → JSON")
	var plain: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(10, "tools/call", call), _auth())
	assert_eq([str(plain.headers.get("content-type", "")), JSON.parse_string(plain.body).result.content[0].text], ["application/json", "slow done"], "sin Accept de SSE → JSON")
	_stop()


func test_progress_event_format() -> void:
	assert_eq(McpServer.progress_event(5.0, 2, "run_scene", 20), "event: message\ndata: %s\n\n" % JSON.stringify({"jsonrpc": "2.0", "method": "notifications/progress", "params": {"progressToken": 5, "progress": 2, "message": "godot.run_scene still running (20 s)"}}), "token entero sin .0")
	assert_eq(McpServer.progress_token_of({"params": {"_meta": {"progressToken": "a"}}}), "a", "token")
	assert_eq([McpServer.progress_token_of({"params": {}}), McpServer.progress_token_of({})], [null, null], "sin token")


## fix-a #9: una tool que no termina no manda progreso para siempre: pasado stream_max_ms contesta un
## error con su id y la conexión queda libre.
func test_stream_has_a_cap() -> void:
	_start()
	_server.stream_after_ms = 50
	_server.progress_every_ms = 50
	_server.stream_max_ms = 400
	var never := Object.new()
	never.add_user_signal("never")
	_server.registry.register(McpTool.create("stuck", "run", "No vuelve", {}, [], func(_args: Dictionary) -> String:
		await Signal(never, "never")
		return "unreachable"))
	var sse := PackedStringArray(["Accept: application/json, text/event-stream"])
	var started := Time.get_ticks_msec()
	var streamed: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(11, "tools/call", {"name": "stuck", "arguments": {}, "_meta": {"progressToken": 1}}), _auth(sse))
	var events := _sse_data(streamed.body)
	assert_true(Time.get_ticks_msec() - started < 3000, "contestó al llegar al tope")
	assert_true(events.size() >= 2 and events[0].get("method") == "notifications/progress", "con progreso antes · %s" % streamed.body)
	assert_eq(events[-1].id, 11.0, "la respuesta lleva el id")
	assert_true(str(events[-1].error.message).begins_with("godot.stuck did not finish within"), "es un error · %s" % [events[-1]])
	var after: Dictionary = await _request(HTTPClient.METHOD_POST, "/mcp", _rpc(12, "ping"), _auth())
	assert_eq(after.status, 200, "el server sigue atendiendo")
	never.free()
	_stop()


## fix-a #25: el stream va en chunks y la conexión sigue viva: un request mandado detrás de un
## tools/call largo en la misma conexión tiene su respuesta.
func test_pipelined_request_after_a_stream() -> void:
	_start()
	_server.stream_after_ms = 50
	_server.progress_every_ms = 100
	var tree := Engine.get_main_loop() as SceneTree
	_server.registry.register(McpTool.create("slow", "run", "Tarda", {}, [], func(_args: Dictionary) -> String:
		await tree.create_timer(0.4).timeout
		return "slow done"))
	var peer := StreamPeerTCP.new()
	peer.connect_to_host(McpServer.HOST, _server.port())
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		peer.poll()
		await tree.process_frame
	var slow := _rpc(1, "tools/call", {"name": "slow", "arguments": {}, "_meta": {"progressToken": "t"}})
	var ping := _rpc(2, "ping")
	var raw := "POST /mcp HTTP/1.1\r\nHost: x\r\nAccept: application/json, text/event-stream\r\nAuthorization: Bearer %s\r\nContent-Length: %d\r\n\r\n%s" % [_server.token, slow.length(), slow]
	raw += "POST /mcp HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\nContent-Length: %d\r\n\r\n%s" % [_server.token, ping.length(), ping]
	peer.put_data(raw.to_utf8_buffer())
	var received := ""
	while not received.contains("\"id\":2") and Time.get_ticks_msec() < deadline and peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		peer.poll()
		var available := peer.get_available_bytes()
		if available > 0:
			received += (peer.get_data(available)[1] as PackedByteArray).get_string_from_utf8()
		await tree.process_frame
	assert_true(received.contains("Transfer-Encoding: chunked") and not received.contains("Connection: close"), "stream en chunks · " + received.left(200))
	assert_true(received.contains("slow done") and received.contains("\r\n0\r\n\r\n"), "la respuesta y el chunk final · " + received)
	assert_true(received.contains("\"id\":2") and received.find("slow done") < received.find("\"id\":2"), "el ping de atrás contestado, en orden · " + received.right(300))
	peer.disconnect_from_host()
	_stop()


func _sse_data(body: String) -> Array:
	var events: Array = []
	for line: String in body.split("\n"):
		if line.begins_with("data: "):
			events.append(JSON.parse_string(line.trim_prefix("data: ")))
	return events


## fix-a #8 (revisión de next2): el shim stdio de verdad, en su proceso. El editor corta el stream de
## un tools/call antes de la respuesta (se cerró o recargó el addon): el cliente recibe un error -32603
## con el id entero, en vez de esperar esa respuesta para siempre.
func test_stdio_shim_answers_a_cut_stream() -> void:
	_start()
	_server.stream_after_ms = 50
	_server.progress_every_ms = 100
	var tree := Engine.get_main_loop() as SceneTree
	var released: Array = [false]
	_server.registry.register(McpTool.create("hang", "run", "No termina", {}, [], func(_args: Dictionary) -> String:
		while not released[0]:
			await tree.process_frame
		return "late"))
	var entry := StdioShimInstaller.server_entry("godot", _server.url(), _server.token)
	assert_false(entry.is_empty(), "shim instalado")
	var env: Dictionary = {}
	for item: Dictionary in entry.env:
		env[item.name] = item.value
	var process := AgentProcess.new()
	var lines: Array[String] = []
	process.line_received.connect(func(line: String) -> void: lines.append(line))
	assert_true(process.start(entry.command, PackedStringArray(entry.args), env), "el shim arranca")
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "cut-test", "version": "1"}}}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "method": "notifications/initialized"}))
	process.send_line(JSON.stringify({"jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": {"name": "hang", "arguments": {}, "_meta": {"progressToken": "p"}}}))
	var progressed := func() -> bool: return lines.any(func(line: String) -> bool: return line.contains("notifications/progress"))
	var deadline := Time.get_ticks_msec() + 20000
	while not progressed.call() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	assert_true(progressed.call(), "el stream empezó (progreso) · %s" % [lines])
	_server.stop()  # como el editor que se cierra a mitad de la llamada
	var answer: Array = [null]
	deadline = Time.get_ticks_msec() + 10000
	while answer[0] == null and Time.get_ticks_msec() < deadline:
		for line: String in lines:
			var parsed: Variant = JSON.parse_string(line)
			if parsed is Dictionary and parsed.get("id") is float and int(parsed.id) == 7:
				answer[0] = line
		await tree.process_frame
	process.stop()
	released[0] = true
	await tree.process_frame
	assert_true(answer[0] != null, "el shim contesta el id 7 · %s" % [lines])
	if answer[0] != null:
		assert_true(str(answer[0]).contains("\"id\":7,") and str(answer[0]).contains("\"code\":-32603"), "error -32603 con el id entero · " + str(answer[0]))
	_server.queue_free()


## m13-43: en un frame anidado (EditorProgress → Main::iteration en medio del frame) no se atiende;
## el _process del frame de afuera vuelve a atender.
func test_nested_frame_holds_dispatch() -> void:
	_start()
	_server._open_frames = 0
	_server._on_process_frame()
	assert_false(_server.in_nested_frame(), "un frame normal no es anidado")
	_server._on_process_frame()
	assert_true(_server.in_nested_frame(), "un process_frame antes del _process del anterior: anidado")
	_server._process(0.0)
	assert_false(_server.in_nested_frame(), "vuelto al frame de afuera ya no es anidado")
	_server._process(0.0)
	assert_eq(_server._open_frames, 0, "el frame de afuera cierra la cuenta")
	_server._process(0.0)
	assert_eq(_server._open_frames, 0, "sin frames abiertos no baja de cero")
	_stop()
