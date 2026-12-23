class_name FuzzLog extends Logger
## Test helper (NET-23): counts every engine and script error raised while a fuzz sweep runs, so "zero exceptions" is an
## assertion and not a property of the console output. GDScript runtime errors abort the failing function and carry on, so
## a sweep that only checked return values would pass over them. Warnings are counted apart. `install` / `uninstall` pair
## with OS.add_logger / OS.remove_logger.

const ERROR_WARNING: int = 1            ## Logger.ERROR_TYPE_WARNING
const ERROR_SCRIPT: int = 2             ## Logger.ERROR_TYPE_SCRIPT

var errors: int = 0
var script_errors: int = 0
var warnings: int = 0
var first: String = ""                  ## the first error's text and site
var _lock: Mutex = Mutex.new()


static func install() -> FuzzLog:
	var l: FuzzLog = FuzzLog.new()
	OS.add_logger(l)
	return l


func uninstall() -> void:
	OS.remove_logger(self)


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
		error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	_lock.lock()
	if error_type == ERROR_WARNING:
		warnings += 1
	else:
		errors += 1
		script_errors += 1 if error_type == ERROR_SCRIPT else 0
		if first.is_empty():
			first = "%s:%d %s %s %s" % [file, line, function, code, rationale]
	_lock.unlock()


## print_error text is not an "error" to _log_error: the UTF-8 parser reports through it.
func _log_message(message: String, error: bool) -> void:
	if not error:
		return
	_lock.lock()
	errors += 1
	if first.is_empty():
		first = message.strip_edges()
	_lock.unlock()
