class_name CrashTail extends Logger
## Keeps the last lines of the engine log in a file, so they are still there after the process died (NET-41). Registered
## with `OS.add_logger`: it sees prints, warnings and errors. A line from another thread is handed to the main thread
## (ADR-14: no locks). Writes are limited per second; `flush` writes what was held back.

const WRITES_PER_SECOND: int = 20
const MSEC_PER_SECOND: int = 1000

var path: String = ""
var max_bytes: int = 16384
var line_max_chars: int = 1000
var dirty: bool = false

var _lines: PackedStringArray = PackedStringArray()
var _bytes: int = 0
var _window_ms: int = 0
var _writes: int = 0


func _init(p_path: String, p_max_bytes: int, p_line_max_chars: int) -> void:
	path = p_path
	max_bytes = p_max_bytes
	line_max_chars = p_line_max_chars


func _log_message(message: String, error: bool) -> void:
	_route(("ERROR: " if error else "") + message.strip_edges(false, true), error)


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
		error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var kind: String = "WARNING" if error_type == ERROR_TYPE_WARNING else "ERROR"
	var text: String = "%s: %s\n   at: %s (%s:%d)" % [kind, rationale if not rationale.is_empty() else code, function, file, line]
	for trace: ScriptBacktrace in script_backtraces:
		if not trace.is_empty():
			text += "\n" + trace.format()
	_route(text, true)


func _route(text: String, urgent: bool) -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		add_line(text, urgent)
	else:
		add_line.call_deferred(text, urgent)


## Appends one entry and writes the file; `urgent` entries (errors) get twice the per-second write allowance.
func add_line(text: String, urgent: bool = false) -> void:
	var entry: String = text.left(line_max_chars)
	var _a: bool = _lines.append(entry)
	_bytes += entry.to_utf8_buffer().size() + 1
	while _lines.size() > 1 and _bytes > max_bytes:
		_bytes -= _lines[0].to_utf8_buffer().size() + 1
		_lines.remove_at(0)
	dirty = true
	var now: int = Time.get_ticks_msec()
	if now - _window_ms >= MSEC_PER_SECOND:
		_window_ms = now
		_writes = 0
	if _writes < WRITES_PER_SECOND or (urgent and _writes < 2 * WRITES_PER_SECOND):
		flush()


func flush() -> void:
	if not dirty:
		return
	_writes += 1
	dirty = false
	var _r: Result = Saves.try_write_text(path, "\n".join(_lines) + "\n")   # a failure is not logged: it would recurse
