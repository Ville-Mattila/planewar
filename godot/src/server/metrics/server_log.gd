class_name ServerLog extends RefCounted
## The match process's JSON log (04 s14; NET-35): one object per line on stdout, which journald files under the
## process's identifier. `install` takes over `Log`'s sink, so every Log call becomes a line with event "log"; `event`
## writes a structured line. Text and string fields are scrubbed (`scrub`): no address, account id, token or key.

const LEVELS: PackedStringArray = ["DEBUG", "INFO", "WARN", "ERROR"]   ## by Log.Level
const REDACTED: String = "<redacted>"
## IPv4, IPv6, UUID (user ids), hex of 16 or more digits, JWTs, base64 runs of 32 or more characters.
const PATTERNS: PackedStringArray = [
	"\\b(\\d{1,3}\\.){3}\\d{1,3}\\b",
	"\\b([0-9a-fA-F]{1,4}:){3,}[0-9a-fA-F:]*|[0-9a-fA-F]{0,4}::[0-9a-fA-F:]+",
	"\\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\b",
	"\\b[0-9a-fA-F]{16,}\\b",
	"eyJ[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)+",
	"[A-Za-z0-9_+/=-]{32,}(\\.[A-Za-z0-9_+/=-]+)*"]

static var current: ServerLog = null              ## the installed one; null = `event` goes through Log
static var _scrubbers: Array[RegEx] = []

var match_id: String = ""
var session: ServerSession = null                 ## supplies the line's `tick`
var out: Callable = Callable()                    ## (line: String); invalid = print (tests capture here)


func install() -> void:
	current = self
	Log.set_sink(sink)


func uninstall() -> void:
	if current == self:
		current = null
		Log.set_sink(Callable())


## `Log`'s sink.
func sink(level: int, tag: StringName, msg: String) -> void:
	write(level, tag, &"log", {}, msg)


## One line: {t, level, match_id, tick, tag, event, ...fields, msg}. `t` = unix milliseconds.
func write(level: int, tag: StringName, event_name: StringName, fields: Dictionary, msg: String = "") -> void:
	var row: Dictionary = {"t": floori(Time.get_unix_time_from_system() * 1000.0), "level": LEVELS[level],
			"match_id": match_id, "tick": 0 if session == null else session.world().tick(), "tag": String(tag),
			"event": String(event_name)}
	for key: String in fields:
		var value: Variant = fields[key]
		if value is String or value is StringName:
			row[key] = scrub(str(value))
		else:
			row[key] = value
	if not msg.is_empty():
		row["msg"] = scrub(msg)
	var line: String = JSON.stringify(row, "", false)
	if out.is_valid():
		var _r: Variant = out.call(line)
	else:
		print(line)


## A structured server event. Without an installed ServerLog (offline and listen hosts) it is an ordinary Log line.
static func event(level: int, event_name: StringName, fields: Dictionary) -> void:
	if current != null:
		current.write(level, &"server", event_name, fields)
		return
	var text: String = "%s %s" % [event_name, fields]
	if level >= Log.Level.ERROR:
		Log.error(&"server", text)
	elif level == Log.Level.WARN:
		Log.warn(&"server", text)
	else:
		Log.info(&"server", text)


static func scrub(text: String) -> String:
	if _scrubbers.is_empty():
		for pattern: String in PATTERNS:
			var re: RegEx = RegEx.new()
			var _e: Error = re.compile(pattern)
			_scrubbers.append(re)
	var result: String = text
	for re: RegEx in _scrubbers:
		result = re.sub(result, REDACTED, true)
	return result
