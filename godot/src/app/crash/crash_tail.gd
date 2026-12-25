class_name CrashTail extends Logger
## Keeps the last lines of the engine log in a file, so they are still there after the process died (NET-41). Registered
## with `OS.add_logger`: it sees prints, warnings and errors. A line from another thread is handed to the main thread
## (ADR-14: no locks). The file is rewritten at most once per WRITE_INTERVAL_MS, however fast the log grows; the one
## exception is the engine crash handler's end marks, after which no later chance to write exists.

const WRITE_INTERVAL_MS: int = 1000
const DYING_MARKS: PackedStringArray = ["-- END OF C++ BACKTRACE --", "-- END OF GDSCRIPT BACKTRACE --"]

var path: String = ""
var max_bytes: int = 16384
var line_max_chars: int = 1000
var dirty: bool = false
var writes: int = 0
var clock: Callable = Callable()   ## test seam: Callable() -> int, milliseconds

var _lines: PackedStringArray = PackedStringArray()
var _bytes: int = 0
var _written_ms: int = -WRITE_INTERVAL_MS


func _init(p_path: String, p_max_bytes: int, p_line_max_chars: int) -> void:
	path = p_path
	max_bytes = p_max_bytes
	line_max_chars = p_line_max_chars


func _log_message(message: String, error: bool) -> void:
	_route(("ERROR: " if error else "") + message.strip_edges(false, true))


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
		error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var kind: String = "WARNING" if error_type == ERROR_TYPE_WARNING else "ERROR"
	var text: String = "%s: %s\n   at: %s (%s:%d)" % [kind, rationale if not rationale.is_empty() else code, function, file, line]
	for trace: ScriptBacktrace in script_backtraces:
		if not trace.is_empty():
			text += "\n" + trace.format()
	_route(text)


func _route(text: String) -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		add_line(text)
	else:
		add_line.call_deferred(text)


func add_line(text: String) -> void:
	var entry: String = text.left(line_max_chars)
	var _a: bool = _lines.append(entry)
	_bytes += entry.to_utf8_buffer().size() + 1
	while _lines.size() > 1 and _bytes > max_bytes:
		_bytes -= _lines[0].to_utf8_buffer().size() + 1
		_lines.remove_at(0)
	dirty = true
	for mark: String in DYING_MARKS:
		if entry.contains(mark):
			flush()
			return
	flush_due()


## Writes what is held back, if the last write is old enough. The owner calls this every frame.
func flush_due() -> void:
	if dirty and _now() - _written_ms >= WRITE_INTERVAL_MS:
		flush()


## Writes now, whatever the interval (going to the background, the engine dying).
func flush() -> void:
	if not dirty:
		return
	writes += 1
	_written_ms = _now()
	dirty = false
	var _r: Result = Saves.try_write_text(path, "\n".join(_lines) + "\n")   # a failure is not logged: it would recurse


func _now() -> int:
	if clock.is_valid():
		var ms: int = clock.call()
		return ms
	return Time.get_ticks_msec()
