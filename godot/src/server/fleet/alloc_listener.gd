class_name AllocListener extends RefCounted
## The match process's loopback control port (04 s9.3; NET-30): the FleetAgent relays `POST /allocate` `{config, blocks}`
## with the process token as bearer and takes the status as the ACK. `GET /health` is 200 without a bearer (the agent's
## liveness probe; anything else is 404), so the port is polled from pre-warm to exit, also during a match. Binds
## loopback only; a request is at most HEAD_MAX of headers and MAX_BYTES of body, read READ_MAX per tick within
## TIMEOUT_MS; it is answered with a status and no body and closed. No threads.

const BIND: String = "127.0.0.1"
const PORT_BASE: int = 32000
const PATH: String = "/allocate"
const HEALTH_PATH: String = "/health"
const HEAD_MAX: int = 8 * 1024                ## the header part, without its closing empty line
const MAX_BYTES: int = 65536                ## the body
const READ_MAX: int = 16384                 ## per connection and tick
const TIMEOUT_MS: int = 3000
const MAX_CONNECTIONS: int = 4

var handler: Callable = Callable()          ## (body: Dictionary) -> int, the HTTP status
var token: String = ""                      ## the bearer `POST /allocate` must carry ("" = none asked)

var _server: TCPServer = TCPServer.new()
var _peers: Array[StreamPeerTCP] = []
var _data: Array[PackedByteArray] = []
var _since: PackedInt64Array = PackedInt64Array()


func listen(port: int) -> Error:
	return _server.listen(port, BIND)


func close() -> void:
	for p: StreamPeerTCP in _peers:
		p.disconnect_from_host()
	_peers.clear()
	_data.clear()
	_since.clear()
	_server.stop()


func poll() -> void:
	while _server.is_listening() and _server.is_connection_available():
		var peer: StreamPeerTCP = _server.take_connection()
		if _peers.size() >= MAX_CONNECTIONS:
			peer.disconnect_from_host()
			continue
		_peers.append(peer)
		_data.append(PackedByteArray())
		var _a: bool = _since.push_back(Time.get_ticks_msec())
	var i: int = _peers.size() - 1
	while i >= 0:
		if _serve(i):
			_peers[i].disconnect_from_host()
			_peers.remove_at(i)
			_data.remove_at(i)
			_since.remove_at(i)
		i -= 1


# True when connection `i` is over.
func _serve(i: int) -> bool:
	var peer: StreamPeerTCP = _peers[i]
	var _p: Error = peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return true
	var n: int = mini(mini(peer.get_available_bytes(), READ_MAX), HEAD_MAX + 4 + MAX_BYTES - _data[i].size())
	var status: int = 0
	if n > 0:                                   # nothing new, nothing to look at
		var got: Array = peer.get_partial_data(n)
		var chunk: PackedByteArray = got[1]
		_data[i].append_array(chunk)
		status = _answer(_data[i])
	if status == 0:
		return Time.get_ticks_msec() - _since[i] > TIMEOUT_MS
	var reply: String = "HTTP/1.1 %d X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % status
	var _s: Error = peer.put_data(reply.to_ascii_buffer())
	return true


# The status to send, 0 while the request is incomplete.
func _answer(data: PackedByteArray) -> int:
	var start: String = data.slice(0, mini(data.size(), HEAD_MAX + 4)).get_string_from_ascii()
	var head_end: int = start.find("\r\n\r\n")
	if head_end < 0:
		return 413 if data.size() >= HEAD_MAX + 4 else 0
	var text: String = start.substr(0, head_end)
	var lines: PackedStringArray = text.split("\r\n")
	var request: PackedStringArray = lines[0].split(" ")
	if request.size() != 3:
		return 400
	if request[0] == "GET" and request[1] == HEALTH_PATH:
		return 200
	if request[0] != "POST" or request[1] != PATH:
		return 404
	var length: int = -1
	var bearer: String = ""
	for line: String in lines.slice(1):
		if line.to_lower().begins_with("content-length:"):
			length = line.get_slice(":", 1).strip_edges().to_int()
		elif line.to_lower().begins_with("authorization: bearer "):
			bearer = line.substr(22).strip_edges()
	if length < 0 or length > MAX_BYTES:
		return 411 if length < 0 else 413
	var from: int = head_end + 4
	if data.size() - from < length:
		return 0
	if not token.is_empty() and not _same(bearer, token):
		return 401                              # after the body: closing on unread bytes would reset the reply away
	var json: JSON = JSON.new()                # parse() reports by return value, parse_string() logs an engine error
	var parsed: Error = json.parse(data.slice(from, from + length).get_string_from_utf8())
	var body: Variant = json.data if parsed == OK else null
	if not body is Dictionary or not handler.is_valid():
		return 400
	var status: int = handler.call(body)
	return status


# Constant time over digests.
static func _same(a: String, b: String) -> bool:
	return Crypto.new().constant_time_compare(a.sha256_buffer(), b.sha256_buffer())

