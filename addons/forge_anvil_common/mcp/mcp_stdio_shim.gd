extends SceneTree
## Shim stdio → HTTP para agentes que no soportan MCP por HTTP (spec §4.3). Lee mensajes
## JSON-RPC por stdin (uno por línea), los reenvía por POST al server MCP del editor y escribe las
## respuestas en stdout. URL y token llegan por env (GODOT_AGENT_MCP_URL, GODOT_AGENT_MCP_TOKEN), o
## del archivo de conexión de AnvilMcp (GODOT_AGENT_MCP_CONNECTION, D63): se vuelve a leer en cada conexión
## nueva, así que la misma config sigue andando cuando el editor reinicia con otro puerto.
## Corre en un proyecto vacío propio (ver StdioShimInstaller): no carga nada del proyecto del
## usuario ni del addon.

const STDIN_BUFFER := 1 << 20
const TIMEOUT_MS := 600000  # una tool puede esperar un permiso del usuario
const POLL_MS := 5
const STREAM_CUT := "the editor closed the event stream before the tool answered (the editor or the addon restarted, or it took too long)"

var _thread: Thread
var _done: bool = false
var _host: String = ""
var _port: int = 0
var _path: String = "/mcp"
var _token: String = ""
var _session_id: String = ""
var _client: HTTPClient
var _connection_file: String = ""
## Cada tools/call va en un hilo con su conexión: una tool que espera un permiso no frena las demás.
var _workers: Array[Thread] = []
var _lock := Mutex.new()
static var _print_lock := Mutex.new()


func _initialize() -> void:
	_connection_file = OS.get_environment("GODOT_AGENT_MCP_CONNECTION")
	if _connection_file.is_empty():
		_set_target(OS.get_environment("GODOT_AGENT_MCP_URL"), OS.get_environment("GODOT_AGENT_MCP_TOKEN"))
		if _host.is_empty() or _port <= 0 or _token.is_empty():
			printerr("mcp_stdio_shim: GODOT_AGENT_MCP_URL or GODOT_AGENT_MCP_TOKEN is missing")
			quit(2)
			return
	_thread = Thread.new()
	_thread.start(_pump)


func _process(_delta: float) -> bool:
	_lock.lock()
	var finished := _workers.filter(func(worker: Thread) -> bool: return not worker.is_alive())
	for worker: Thread in finished:
		_workers.erase(worker)
	var working := not _workers.is_empty()
	_lock.unlock()
	for worker: Thread in finished:
		worker.wait_to_finish()
	if _done and _thread and not working:
		_thread.wait_to_finish()
		_thread = null
	return _done and not working


## Thread: stdin → POST → stdout. Lo que no es tools/call va en orden por la conexión compartida.
func _pump() -> void:
	while true:
		var line := OS.read_string_from_stdin(STDIN_BUFFER).strip_edges()
		if line.is_empty():
			# El cliente nunca manda líneas vacías: vacío es EOF.
			_done = true
			return
		var message: Variant = JSON.parse_string(line)
		if message is Dictionary and message.get("method") == "tools/call":
			var worker := Thread.new()
			_lock.lock()
			_workers.append(worker)
			_lock.unlock()
			worker.start(_answer.bind(line, message, false))
		else:
			_answer(line, message, true)


func _answer(line: String, message: Variant, shared: bool) -> void:
	var reply := _post(line, shared)
	var status: int = reply[0]
	var body: String = reply[1]
	if status == 200 and not body.is_empty():
		_print(body)
	elif status != 202 and message is Dictionary and message.has("id"):
		var error := {"code": -32603, "message": "Editor MCP server: HTTP %d %s" % [status, body.left(200)]}
		_print(JSON.stringify({"jsonrpc": "2.0", "id": json_id(message.id), "error": error}))


## Una línea entera de stdout por mensaje, aunque escriban varios hilos.
static func _print(text: String) -> void:
	_print_lock.lock()
	print(text)
	_print_lock.unlock()


func _set_target(url: String, token: String) -> void:
	var without_scheme := url.trim_prefix("http://")
	var host_port := without_scheme.get_slice("/", 0)
	_host = host_port.get_slice(":", 0)
	_port = int(host_port.get_slice(":", 1))
	_path = "/" + without_scheme.get_slice("/", 1) if without_scheme.contains("/") else "/mcp"
	_token = token


## Relee el archivo de conexión. Si el editor reinició (otra URL), la sesión MCP vieja ya no existe.
func _reload_connection() -> void:
	_lock.lock()
	_reload_target()
	_lock.unlock()


func _reload_target() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(_connection_file)) if FileAccess.file_exists(_connection_file) else null
	var url := str(data.get("url", "")) if data is Dictionary else ""
	if url != "http://%s:%d%s" % [_host, _port, _path]:
		_session_id = ""
	_set_target(url, str(data.get("token", "")) if data is Dictionary else "")


## El id como vino: JSON.parse_string da float, y «5.0» no es el id 5 para un cliente que los tipa.
static func json_id(id: Variant) -> Variant:
	if id is float and is_equal_approx(id, roundf(id)):
		return int(id)
	return id


## Devuelve [status, body]. status 0 si no se pudo conectar. `shared`: por la conexión del hilo de
## stdin; si no, por una propia que se cierra al terminar.
func _post(body: String, shared: bool = true) -> Array:
	var client: HTTPClient = null
	for attempt in 2:
		client = _connected(_client if shared else client)
		if shared:
			_client = null  # vuelve al final si la respuesta llegó entera
		if client == null:
			continue
		var headers: PackedStringArray = [
			"Content-Type: application/json",
			"Accept: application/json, text/event-stream",
			"Authorization: Bearer " + _token,
		]
		if not _session_id.is_empty():
			headers.append("Mcp-Session-Id: " + _session_id)
		if client.request(HTTPClient.METHOD_POST, _path, headers, body) != OK:
			client = null
			continue
		var deadline := Time.get_ticks_msec() + TIMEOUT_MS
		while client.get_status() == HTTPClient.STATUS_REQUESTING and Time.get_ticks_msec() < deadline:
			client.poll()
			OS.delay_msec(POLL_MS)
		if not client.has_response():
			client = null
			continue
		var status := client.get_response_code()
		var response_headers := client.get_response_headers_as_dictionary()
		var event_stream := false
		for key: String in response_headers:
			if key.to_lower() == "mcp-session-id":
				_lock.lock()
				_session_id = str(response_headers[key])
				_lock.unlock()
			elif key.to_lower() == "content-type":
				event_stream = str(response_headers[key]).begins_with("text/event-stream")
		var data := PackedByteArray()
		var pending := PackedByteArray()
		var answered: Array = [false]
		while client.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < deadline:
			client.poll()
			var chunk := client.read_response_body_chunk()
			if chunk.is_empty():
				OS.delay_msec(POLL_MS)
			elif event_stream:
				# Una tool larga (m11-47): cada evento (progreso y al final la respuesta) sale apenas
				# llega, y el plazo se cuenta desde el último.
				deadline = Time.get_ticks_msec() + TIMEOUT_MS
				pending.append_array(chunk)
				pending = _print_events(pending, answered)
			else:
				data.append_array(chunk)
		if event_stream:
			client = null
			# El stream se cortó antes de la respuesta (el editor se cerró o recargó el addon, o venció
			# el plazo): el cliente recibe un error para ese id en vez de esperarlo para siempre.
			if not answered[0]:
				return [0, STREAM_CUT]
			return [202, ""]
		if shared:
			_client = client
		if status == 404:
			_session_id = ""  # el editor reinició el server: el cliente tiene que reinicializar
		return [status, data.get_string_from_utf8()]
	if not _connection_file.is_empty() and _port <= 0:
		return [0, "the Godot editor with AnvilMcp is not open in this project (%s doesn't exist)" % _connection_file]
	return [0, "could not connect to the editor"]


## Escribe en stdout el `data` de cada evento SSE completo de `bytes` (los separa una línea vacía;
## los comentarios no) y devuelve los bytes del evento que todavía no terminó. Se decodifica solo
## hasta el último evento completo: un chunk puede cortar un carácter UTF-8. `answered[0]` pasa a
## true cuando sale la respuesta (un mensaje con id y result o error), no solo progreso.
static func _print_events(bytes: PackedByteArray, answered: Array = [false]) -> PackedByteArray:
	var last := -1
	for i in range(bytes.size() - 1, 0, -1):
		if bytes[i] == 10 and (bytes[i - 1] == 10 or (bytes[i - 1] == 13 and i >= 3 and bytes[i - 2] == 10)):
			last = i
			break
	if last < 0:
		return bytes
	var text := bytes.slice(0, last + 1).get_string_from_utf8().replace("\r\n", "\n")
	for event: String in text.split("\n\n", false):
		var lines: PackedStringArray = []
		for line: String in event.split("\n"):
			if line.begins_with("data:"):
				lines.append(line.trim_prefix("data:").strip_edges(true, false))
		if not lines.is_empty():
			var data := "\n".join(lines)
			var parsed: Variant = JSON.parse_string(data)
			if parsed is Dictionary and parsed.has("id") and (parsed.has("result") or parsed.has("error")):
				answered[0] = true
			_print(data)
	return bytes.slice(last + 1)


## `client` si sigue conectado; si no, uno nuevo conectado al editor, o null.
func _connected(client: HTTPClient) -> HTTPClient:
	if client and client.get_status() == HTTPClient.STATUS_CONNECTED:
		return client
	if not _connection_file.is_empty():
		_reload_connection()
	_lock.lock()
	var host := _host
	var port := _port
	_lock.unlock()
	if host.is_empty() or port <= 0:
		return null
	client = HTTPClient.new()
	if client.connect_to_host(host, port) != OK:
		return null
	var deadline := Time.get_ticks_msec() + 5000
	while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING] and Time.get_ticks_msec() < deadline:
		client.poll()
		OS.delay_msec(POLL_MS)
	return client if client.get_status() == HTTPClient.STATUS_CONNECTED else null
