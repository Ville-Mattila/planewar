class_name CrashStore extends RefCounted
## The crash bookkeeping under `user://crash/` (NET-41). `session.json` exists while a session is running; a session that
## finds one left behind turns it and `tail.log` into `pending.json`, the report to send. A clean exit or (mobile, web)
## going to the background removes it. Holds no account or device id.

const SESSION: String = "session.json"
const TAIL: String = "tail.log"
const PENDING: String = "pending.json"
const SIGNAL_UNCLEAN: String = "unclean_exit"
const SIGNAL_HANDLER: String = "crash_handler"
const HANDLER_MARKS: PackedStringArray = ["CrashHandlerException", "handle_crash"]
const ERROR_MARK: String = "ERROR"

var dir: String = ""
var tail_max_bytes: int = 16384
var _marker: Dictionary = {}


func _init(p_dir: String, p_tail_max_bytes: int) -> void:
	dir = p_dir
	tail_max_bytes = p_tail_max_bytes


func tail_path() -> String:
	return dir.path_join(TAIL)


## Starts a session: a marker left by the last one becomes the pending report (with `require_error`, only when its tail
## holds an error: a closed web tab leaves a marker too), then this session's marker is written.
func begin(build_id: String, platform: String, require_error: bool) -> void:
	var _d: Result = Saves.try_make_dir(dir)
	var last: Dictionary = _read(SESSION)
	if not last.is_empty():
		_keep(last)
	var _t: Result = Saves.try_remove(tail_path())
	_marker = {"build_id": build_id, "platform": platform, "session_kind": "menu", "require_error": require_error}
	resume()


func _keep(last: Dictionary) -> void:
	var read: Result = Saves.try_read_text(tail_path())
	var raw: String = str(read.value) if read.ok else ""
	if last.get("require_error", false) == true and not raw.contains(ERROR_MARK):
		return
	var sig: String = SIGNAL_UNCLEAN
	for mark: String in HANDLER_MARKS:
		if raw.contains(mark):
			sig = SIGNAL_HANDLER
	_write(PENDING, {
		"build_id": str(last.get("build_id", "")), "platform": str(last.get("platform", "")), "signal": sig,
		"log_tail": CrashScrub.tail(CrashScrub.scrub(raw, CrashScrub.os_user_names()), tail_max_bytes),
		"session_kind": str(last.get("session_kind", "menu")),
	})


## Updates one field of the running session's marker ("session_kind", "build_id").
func note(key: String, value: String) -> void:
	if _marker.is_empty() or _marker.get(key) == value:
		return
	_marker[key] = value
	if Saves.try_exists(dir.path_join(SESSION)):
		resume()


func resume() -> void:
	if not _marker.is_empty():
		_write(SESSION, _marker)


## The session ended or may be ended by the OS without it being a crash.
func suspend() -> void:
	var _r: Result = Saves.try_remove(dir.path_join(SESSION))


func pending() -> Dictionary:
	return _read(PENDING)


func discard() -> void:
	var _r: Result = Saves.try_remove(dir.path_join(PENDING))


func _read(file: String) -> Dictionary:
	var r: Result = Saves.try_read_text(dir.path_join(file))
	if not r.ok:
		return {}
	var json: JSON = JSON.new()
	if json.parse(str(r.value)) != OK or not json.data is Dictionary:
		return {}
	var out: Dictionary = json.data
	return out


func _write(file: String, data: Dictionary) -> void:
	var _r: Result = Saves.try_write_text(dir.path_join(file), JSON.stringify(data))
