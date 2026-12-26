class_name MetricsPusher extends RefCounted
## POSTs a metric set to the FleetAgent on this host (04 s14; NET-35) without blocking: `push` starts one request,
## `poll` advances it once per tick. A set that arrives while one is in flight is dropped (the next one replaces it).
## The URL must name a loopback or private address, so the process token never leaves the host.

const TIMEOUT_MS: int = 4000
const WARN_MS: int = 60000                         ## at most one "push failed" line per minute
const LOCAL_HOST: String = "^(127\\.\\d+\\.\\d+\\.\\d+|10\\.\\d+\\.\\d+\\.\\d+|192\\.168\\.\\d+\\.\\d+" \
		+ "|172\\.(1[6-9]|2\\d|3[01])\\.\\d+\\.\\d+|localhost|\\[::1\\]|\\[f[cd][0-9a-fA-F:]+\\])$"

var sent: int = 0                                  ## answered 2xx
var failed: int = 0
var error: String = ""                             ## why the configuration is unusable ("" = it is not)

var _host: String = ""
var _port: int = 0
var _path: String = ""
var _token: String = ""
var _http: HTTPClient = null
var _body: PackedByteArray = PackedByteArray()
var _deadline_ms: int = 0
var _requested: bool = false
var _warned_ms: int = -WARN_MS


func _init(url: String, token: String) -> void:
	var rest: String = url.trim_prefix("http://")
	var authority: String = rest.get_slice("/", 0)
	var colon: int = authority.rfind(":")
	var local: RegEx = RegEx.create_from_string(LOCAL_HOST)
	if rest == url or colon < 0 or not authority.substr(colon + 1).is_valid_int() or token.is_empty() \
			or local.search(authority.left(colon)) == null:
		error = "PW_METRICS_URL must be http://<local address>:<port>/<path>, with PW_PROCESS_TOKEN"
		return
	_host = authority.left(colon).trim_prefix("[").trim_suffix("]")
	_port = authority.substr(colon + 1).to_int()
	_path = rest.substr(authority.length())
	_token = token


func busy() -> bool:
	return _http != null


func push(body: PackedByteArray, now_ms: int) -> void:
	if busy() or not error.is_empty():
		return
	_http = HTTPClient.new()
	_body = body
	_requested = false
	_deadline_ms = now_ms + TIMEOUT_MS
	if _http.connect_to_host(_host, _port) != OK:
		_finish(false, now_ms)


func poll(now_ms: int) -> void:
	if _http == null:
		return
	var _e: Error = _http.poll()
	var status: HTTPClient.Status = _http.get_status()
	if now_ms >= _deadline_ms:
		_finish(false, now_ms)
	elif status == HTTPClient.STATUS_RESOLVING or status == HTTPClient.STATUS_CONNECTING \
			or status == HTTPClient.STATUS_REQUESTING:
		return
	elif _requested:
		var code: int = _http.get_response_code() if _http.has_response() else 0
		_finish(code >= 200 and code < 300, now_ms, code)
	elif status == HTTPClient.STATUS_CONNECTED:
		_requested = true
		var headers: PackedStringArray = ["Authorization: Bearer %s" % _token, "Content-Type: application/json"]
		if _http.request_raw(HTTPClient.METHOD_POST, _path, headers, _body) != OK:
			_finish(false, now_ms)
	else:
		_finish(false, now_ms)


## `code` is the HTTP status of the answer, 0 when there was none. The line names no URL and no token.
func _finish(ok: bool, now_ms: int, code: int = 0) -> void:
	sent += 1 if ok else 0
	failed += 0 if ok else 1
	if not ok and now_ms - _warned_ms >= WARN_MS:
		_warned_ms = now_ms
		Log.warn(&"server", "metric push failed (HTTP status %d), %d so far" % [code, failed])
	_http.close()
	_http = null
