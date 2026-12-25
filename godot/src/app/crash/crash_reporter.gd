class_name CrashReporter extends Node
## The app's crash hook (NET-41, R0 C2-24, 04 s9.3). `start` records the session and the log tail on this machine;
## `send_pending` posts the last session's report to FleetManager, only with consent (`allowed`) and a configured url.
## Without consent the pending report is deleted. `send_early` does the same before the settings load, on the last
## known consent, so a crash during boot is still reported. A refused report is dropped, a failed one is kept.

signal send_finished(sent: bool)

const CONFIG: String = "res://content/ui/crash.json"
const DIR: String = "user://crash"
const SETTING: StringName = &"crash_reports"
const HTTP_NO_CONTENT: int = 204
const HTTP_BAD_REQUEST: int = 400
const HTTP_TOO_LARGE: int = 413
const LOCAL_URL: String = "^http://(127\\.0\\.0\\.1|localhost)(:\\d+)?/"
const MAX_FRAME_MS: int = 250   ## the most one frame counts towards the send deadline: a stall is not a slow server
const MSEC: float = 1000.0

static var config_path: String = CONFIG   ## test seam, read by `_init`
static var directory: String = DIR        ## test seam, read by `start_default`

var url: String = ""
var timeout_s: float = 10.0
var tail_max_bytes: int = 16384
var line_max_chars: int = 1000
var suspend_in_background: bool = false
var store: CrashStore = null
var tail: CrashTail = null

var _lock: TCPServer = null   ## held while this copy runs: a taken port tells other copies its marker is live
var _http: HTTPRequest = null
var _again: bool = false     ## asked to send while a request was open: send again if that one fails
var _waited_ms: int = 0
var _seen_ms: int = -1       ## clock at the last processed frame of the open request; -1 = none yet


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(config_path))
	if parsed is Dictionary:
		var cfg: Dictionary = parsed
		url = str(cfg.get("url", ""))
		timeout_s = SettingsDefs.num(cfg.get("timeout_s"), timeout_s)
		tail_max_bytes = int(SettingsDefs.num(cfg.get("tail_max_bytes"), tail_max_bytes))
		line_max_chars = int(SettingsDefs.num(cfg.get("line_max_chars"), line_max_chars))


## Consent: the player switched the setting on, and the stored age band is known and not under 13.
static func allowed(opted_in: bool, age_band: StringName) -> bool:
	return opted_in and not age_band.is_empty() and age_band != AgeBand.name_of(AgeBand.Band.UNDER_13)


static func url_ok(address: String) -> bool:
	return address.begins_with("https://") or RegEx.create_from_string(LOCAL_URL).search(address) != null


## The app's facts. On mobile and web the OS may end a background app, so only a foreground death counts; on web a
## closed tab cannot be told from a crash, so an error line is required as well.
func start_default() -> void:
	var web: bool = OS.has_feature("web")
	suspend_in_background = web or OS.has_feature("mobile")
	start(directory, str(ProjectSettings.get_setting("application/config/version", "0")), OS.get_name().to_lower(), web)


func start(dir: String, build_id: String, platform: String, require_error: bool) -> void:
	var port: int = 0
	if not OS.has_feature("web"):
		_lock = TCPServer.new()
		port = _lock.get_local_port() if _lock.listen(0, "127.0.0.1") == OK else 0
	store = CrashStore.new(dir, tail_max_bytes)
	store.alive = _copy_alive
	store.begin(build_id, platform, require_error, port)
	tail = CrashTail.new(store.tail_path(), tail_max_bytes, line_max_chars)
	OS.add_logger(tail)


## "menu", "offline" or "online".
func set_kind(kind: StringName) -> void:
	if store != null:
		store.note("session_kind", String(kind))


## Adds the content hash once the defs are loaded, so a report names the exact build.
func set_content_hash(hex: String) -> void:
	if store != null and not hex.is_empty():
		var version: String = str(ProjectSettings.get_setting("application/config/version", "0"))
		store.note("build_id", "%s/%s" % [version, hex.left(8)])


## The send before the settings load: only when the last answer on record was yes.
func send_early() -> void:
	if store != null and store.last_consent():
		send_pending(true)


## Records the answer; a no deletes the pending report and stops a send in flight.
func remember_consent(on: bool) -> void:
	if store == null:
		return
	store.remember_consent(on)
	if not on:
		store.discard()
		_again = false
		if _http != null:
			_http.cancel_request()
			_drop_request()


func send_pending(consent: bool) -> void:
	remember_consent(consent)
	if store == null or not consent:
		return
	if _http != null:
		_again = true
		return
	_post()


## The deadline is kept here, not by `HTTPRequest.timeout`: that one also counts the engine's start-up, which can be
## longer than the deadline when the request is made before the first frame.
func _post() -> void:
	var report: Dictionary = store.pending()
	if report.is_empty() or not url_ok(url):
		return
	_http = HTTPRequest.new()
	_http.max_redirects = 0
	add_child(_http)
	_waited_ms = 0
	_seen_ms = -1
	var _c: int = _http.request_completed.connect(_on_completed)
	if _http.request(url, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(report)) != OK:
		_finish(false, false)


func _on_completed(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	var answered: bool = result == HTTPRequest.RESULT_SUCCESS
	var sent: bool = answered and code == HTTP_NO_CONTENT
	_finish(sent, sent or (answered and (code == HTTP_BAD_REQUEST or code == HTTP_TOO_LARGE)))


func _finish(sent: bool, done_with_report: bool) -> void:
	_drop_request()
	if done_with_report:
		store.discard()
	var again: bool = _again and not done_with_report
	_again = false
	if again:
		_post()
	send_finished.emit(sent)


func _drop_request() -> void:
	_http.queue_free()
	_http = null


func _count_deadline() -> void:
	var now: int = Time.get_ticks_msec()
	if _seen_ms >= 0:
		_waited_ms += mini(now - _seen_ms, MAX_FRAME_MS)
	_seen_ms = now
	if _waited_ms >= int(timeout_s * MSEC):
		_http.cancel_request()
		_finish(false, false)


func _copy_alive(marker: Dictionary) -> bool:
	var port: int = str(marker.get("lock", "0")).to_int()
	if port <= 0 or OS.has_feature("web"):
		return false
	var probe: TCPServer = TCPServer.new()
	var taken: bool = probe.listen(port, "127.0.0.1") != OK
	probe.stop()
	return taken


func _process(_delta: float) -> void:
	if tail != null:
		tail.flush_due()
	if _http != null:
		_count_deadline()


func _notification(what: int) -> void:
	if store == null or not suspend_in_background:
		return
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		tail.flush()
		store.suspend()
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		store.resume()


## Leaving the tree is the clean exit (quit, window close, Android back).
func _exit_tree() -> void:
	if tail != null:
		OS.remove_logger(tail)
		tail = null
	if store != null:
		store.finish()
		store = null
	if _lock != null:
		_lock.stop()
		_lock = null
