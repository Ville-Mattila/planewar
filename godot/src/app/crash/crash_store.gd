class_name CrashStore extends RefCounted
## The crash bookkeeping under `user://crash/` (NET-41). Each running copy owns `session-<id>.json` and
## `tail-<id>.log`; a copy that starts and finds a marker whose owner is gone turns it into `pending.json`, the report
## to send. A clean exit removes both files; going to the background (mobile, web) removes the marker. `consent.json`
## keeps the last consent answer for the send that happens before the settings load. No account or device id.

const SESSION_PREFIX: String = "session-"
const TAIL_PREFIX: String = "tail-"
const PENDING: String = "pending.json"
const CONSENT: String = "consent.json"
const SIGNAL_UNCLEAN: String = "unclean_exit"
const SIGNAL_HANDLER: String = "crash_handler"
const HANDLER_MARKS: PackedStringArray = ["CrashHandlerException", "handle_crash"]
const ERROR_MARK: String = "ERROR"

var dir: String = ""
var tail_max_bytes: int = 16384
var id: String = ""
var alive: Callable = Callable()   ## Callable(marker: Dictionary) -> bool: that copy is still running
var _marker: Dictionary = {}


func _init(p_dir: String, p_tail_max_bytes: int, p_id: String = str(OS.get_process_id())) -> void:
	dir = p_dir
	tail_max_bytes = p_tail_max_bytes
	id = p_id


func session_path() -> String:
	return dir.path_join(SESSION_PREFIX + id + ".json")


func tail_path() -> String:
	return dir.path_join(TAIL_PREFIX + id + ".log")


## Starts a session: every marker left by a dead copy becomes the pending report, the newest last (with
## `require_error`, only when its tail holds an error: a closed web tab leaves a marker too), then this copy's marker
## is written. `lock_port` is what `alive` asks about.
func begin(build_id: String, platform: String, require_error: bool, lock_port: int = 0) -> void:
	var _d: Result = Saves.try_make_dir(dir)
	var left: Array[String] = _files(SESSION_PREFIX)
	left.sort_custom(func(a: String, b: String) -> bool:
		return FileAccess.get_modified_time(dir.path_join(a)) < FileAccess.get_modified_time(dir.path_join(b)))
	for file: String in left:
		var last: Dictionary = _read(file)
		if alive.is_valid() and alive.call(last) == true:
			continue
		var log_file: String = TAIL_PREFIX + file.trim_prefix(SESSION_PREFIX).trim_suffix(".json") + ".log"
		if not last.is_empty():
			_keep(last, dir.path_join(log_file))
		var _s: Result = Saves.try_remove(dir.path_join(file))
		var _t: Result = Saves.try_remove(dir.path_join(log_file))
	for file: String in _files(TAIL_PREFIX):   # tails without a marker: ended in the background
		var owner: String = SESSION_PREFIX + file.trim_prefix(TAIL_PREFIX).trim_suffix(".log") + ".json"
		if not Saves.try_exists(dir.path_join(owner)):
			var _r: Result = Saves.try_remove(dir.path_join(file))
	_marker = {"build_id": build_id, "platform": platform, "session_kind": "menu", "require_error": require_error,
		"lock": str(lock_port)}
	resume()


func _keep(last: Dictionary, log_path: String) -> void:
	var read: Result = Saves.try_read_text(log_path)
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
	if Saves.try_exists(session_path()):
		resume()


func resume() -> void:
	if not _marker.is_empty():
		_write(session_path().get_file(), _marker)


## The OS may end the app now without it being a crash.
func suspend() -> void:
	var _r: Result = Saves.try_remove(session_path())


## The clean exit: nothing of this session stays on disk.
func finish() -> void:
	suspend()
	var _r: Result = Saves.try_remove(tail_path())


func pending() -> Dictionary:
	return _read(PENDING)


func discard() -> void:
	var _r: Result = Saves.try_remove(dir.path_join(PENDING))


func remember_consent(on: bool) -> void:
	_write(CONSENT, {"on": on})


func last_consent() -> bool:
	return _read(CONSENT).get("on", false) == true


func _files(prefix: String) -> Array[String]:
	var out: Array[String] = []
	if Saves.simulate_unavailable:
		return out
	for file: String in DirAccess.get_files_at(dir):
		if file.begins_with(prefix):
			out.append(file)
	return out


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
