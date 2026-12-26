class_name FakeFleet extends RefCounted
## Test helper (NET-30): FleetManager behind `FleetAgentClient.opener`. It records every request, answers at once (or,
## with `hold`, when `release` is called; the request has arrived either way), and keeps the first result per match id
## (the real service is idempotent on it).


class Call extends FleetHttpCall:
	func _init(code: int, reply: String = "") -> void:
		done = true
		status = code
		body = reply.to_utf8_buffer()

	func poll() -> void:
		pass


var down: bool = false
var hold: String = ""                              ## answers to URLs containing this wait for `release`
var held: Array[FleetHttpCall] = []
var result_status: int = 200
var upload_status: int = 201
var beat_reply: String = ""
var calls: Array[Dictionary] = []
var results: Dictionary[String, Dictionary] = {}   ## match id -> the stored body
var forwards: int = 0                              ## results forwarded to Nakama: one per match


func open(method: int, url: String, headers: PackedStringArray, body: PackedByteArray, _timeout_ms: int) -> FleetHttpCall:
	calls.append({"method": method, "url": url, "headers": headers, "body": body})
	var call: FleetHttpCall = _answer(method, url, body)
	if not hold.is_empty() and url.contains(hold):
		call.done = false
		held.append(call)
	return call


func release() -> void:
	for call: FleetHttpCall in held:
		call.done = true
	held.clear()


func _answer(method: int, url: String, body: PackedByteArray) -> FleetHttpCall:
	if down:
		return Call.new(0)
	if method == HTTPClient.METHOD_PUT:
		return Call.new(upload_status)
	if url.ends_with("/heartbeat"):
		return Call.new(204 if beat_reply.is_empty() else 200, beat_reply)
	if url.ends_with("/abort"):
		return Call.new(204)
	if result_status == 200:
		post_result(url.get_slice("/matches/", 1).get_slice("/", 0), JSON.parse_string(body.get_string_from_utf8()))
	return Call.new(result_status)


func post_result(match_id: String, doc: Dictionary) -> void:
	if not results.has(match_id):
		results[match_id] = doc
		forwards += 1


## The requests to `endpoint` ("heartbeat", "result", "abort").
func sent(endpoint: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in calls:
		if str(c["url"]).ends_with("/" + endpoint):
			out.append(c)
	return out


static func json_of(call: Dictionary) -> Dictionary:
	var bytes: PackedByteArray = call["body"]
	return JSON.parse_string(bytes.get_string_from_utf8())
