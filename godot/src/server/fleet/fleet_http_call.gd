class_name FleetHttpCall extends RefCounted
## One non-blocking HTTP request over HTTPClient (NET-30): no Nodes, no threads, no await. `poll` until `done`; then
## `status` is the response code, 0 when no response came (resolve, connect, TLS, timeout). The response body is read
## into `body` up to MAX_RESPONSE bytes. HTTPClient sends the request body over further polls; the
## deadline ends a call whose receiver stops reading.

const MAX_RESPONSE: int = 65536

var done: bool = false
var status: int = 0
var body: PackedByteArray = PackedByteArray()

var _http: HTTPClient = null
var _method: int = HTTPClient.METHOD_POST
var _path: String = "/"
var _headers: PackedStringArray = PackedStringArray()
var _payload: PackedByteArray = PackedByteArray()
var _deadline_ms: int = 0
var _sent: bool = false


## Starts `method` on `url` (http or https). A bad URL is a finished call with status 0.
static func start(method: int, url: String, headers: PackedStringArray, payload: PackedByteArray,
		timeout_ms: int) -> FleetHttpCall:
	var c: FleetHttpCall = FleetHttpCall.new()
	c._method = method
	c._headers = headers
	c._payload = payload
	c._deadline_ms = Time.get_ticks_msec() + timeout_ms
	var tls: bool = url.begins_with("https://")
	var rest: String = url.substr(8 if tls else 7)
	var slash: int = rest.find("/")
	var host: String = rest if slash < 0 else rest.substr(0, slash)
	c._path = "/" if slash < 0 else rest.substr(slash)
	var port: int = 443 if tls else 80
	if host.contains(":"):
		port = host.get_slice(":", 1).to_int()
		host = host.get_slice(":", 0)
	c._http = HTTPClient.new()
	c._http.read_chunk_size = MAX_RESPONSE
	if host.is_empty() or c._http.connect_to_host(host, port, TLSOptions.client() if tls else null) != OK:
		c._finish(0)
	return c


func poll() -> void:
	if done:
		return
	if Time.get_ticks_msec() > _deadline_ms or _http.poll() != OK:
		_finish(status)
		return
	match _http.get_status():
		HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING:
			pass
		HTTPClient.STATUS_CONNECTED:
			if not _sent:
				_sent = true
				if _http.request_raw(_method, _path, _headers, _payload) != OK:
					_finish(0)
			else:
				_finish(_http.get_response_code())   # a response without a body
		HTTPClient.STATUS_BODY:
			status = _http.get_response_code()
			body.append_array(_http.read_response_body_chunk())
			if body.size() > MAX_RESPONSE:
				_finish(status)
		_:
			_finish(status if status != 0 else (_http.get_response_code() if _http.has_response() else 0))


func _finish(code: int) -> void:
	done = true
	status = code
	if _http != null:
		_http.close()
