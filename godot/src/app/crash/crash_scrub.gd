class_name CrashScrub extends RefCounted
## Removes what could name a person or a device from a log tail before it leaves the machine (NET-41, 04 s9.3 "no
## PII"). A line with a sensitive word, an @ or an IP address is dropped whole, never edited; a path loses everything
## from the home folder up to its project part. Plain scans, linear in the input. The twin is
## server-ops/fleet-manager/src/scrub.ts; both are held to godot/test/fixtures/crash_scrub.json.

const MAX_LINES: int = 400
const MAX_LINE_CHARS: int = 500
const LINE_GONE: String = "<line removed>"
const PATH_GONE: String = "<path>"
const NAME_GONE: String = "<os>"
const MIN_NAME_CHARS: int = 3
const LONG_RUN: int = 32   ## a word of this many characters with a digit in it is taken for a key, hash or id
## A word (letters only, lower case) that starts or ends with one of KEYS is sensitive unless it is HARMLESS. Lines
## are read twice: as written, and with `_` and `-` removed (`pass_word`, `e-mail`).
const KEYS: PackedStringArray = ["user", "name", "token", "secret", "auth", "passw", "pwd", "mail", "chat", "ticket", "bearer"]
const HARMLESS: PackedStringArray = ["stringname", "nodename", "filename", "pathname", "typename", "classname", "namespace", "rename"]
## Found anywhere in the line with `_` and `-` removed. `session` counts only as a key with a value.
const MARKS: PackedStringArray = ["eyj", "@", "deviceid", "device id", "sessionid", "session id", "session=", "session: ",
	"session\":", "session':"]
const ENGINE_VERSION: String = "Engine version: Godot Engine "   ## its commit hash is not an id of anyone
const MANGLED: String = "_Z"   ## a C++ symbol in a Linux backtrace
const ADDRESS_MARKS: PackedStringArray = ["(+0x", "() [0x", " [0x", "(_z"]
const HOME_MARKS: PackedStringArray = ["/users/", "/home/"]
const KEPT_FROM: PackedStringArray = ["res://", "user://", "/godot/src/", "/godot/scenes/", "/godot/addons/",
	"/godot/test/", "/app_userdata/planewar/"]
const DIGITS: String = "0123456789"
const LETTERS: String = "abcdefghijklmnopqrstuvwxyz"
const HEX: String = "0123456789abcdefABCDEF"


## The names the OS knows the player by (environment only; never a device id).
static func os_user_names() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for key: String in ["USERNAME", "USER"]:
		var v: String = OS.get_environment(key)
		if v.length() >= MIN_NAME_CHARS:
			var _a: bool = out.append(v)
	return out


## The last MAX_LINES lines of `text`, each cleaned or dropped. `names` are replaced before anything else looks.
static func scrub(text: String, names: PackedStringArray = PackedStringArray()) -> String:
	var lines: PackedStringArray = text.split("\n")
	if lines.size() > MAX_LINES:
		lines = lines.slice(lines.size() - MAX_LINES)
	for i: int in lines.size():
		lines[i] = _line(lines[i].trim_suffix("\r"), names)
	return "\n".join(lines)


static func _line(raw: String, names: PackedStringArray) -> String:
	if raw.length() > MAX_LINE_CHARS:
		return LINE_GONE
	var line: String = _plain(raw)
	for name: String in names:
		line = line.replacen(name, NAME_GONE)
	line = _paths(line)
	return LINE_GONE if _sensitive(line) else line


## Control characters (tab apart) become spaces, so a stored report cannot grow sixfold as JSON.
static func _plain(line: String) -> String:
	var out: String = line
	for i: int in line.length():
		var c: int = line.unicode_at(i)
		if (c < 32 and c != 9) or c == 127:
			out[i] = " "
	return out


static func _paths(line: String) -> String:
	var norm: String = line.to_lower().replace("\\", "/")
	var out: String = ""
	var from: int = 0
	while true:
		var at: int = -1
		var mark_size: int = 0
		for mark: String in HOME_MARKS:
			var found: int = norm.find(mark, from)
			if found >= 0 and (at < 0 or found < at):
				at = found
				mark_size = mark.length()
		if at < 0:
			break
		var start: int = at
		if at - 2 >= from and norm[at - 1] == ":" and LETTERS.contains(norm[at - 2]):
			start = at - 2
		var kept: int = -1
		for anchor: String in KEPT_FROM:
			var found: int = norm.find(anchor, at + mark_size - 1)
			if found >= 0 and (kept < 0 or found < kept):
				kept = found
		if kept < 0:
			kept = _binary_at(norm, at + mark_size)
		out += line.substr(from, start - from) + PATH_GONE
		from = line.length() if kept < 0 else kept
	return out + line.substr(from)


## In a backtrace frame (`<folders>/planewar.x86_64() [0x4a8b2c]`) the file name and address stay: the `/` before
## the file name, or -1 when the line carries no address or nothing lies below the user's folder.
static func _binary_at(norm: String, user_at: int) -> int:
	var mark_at: int = -1
	for mark: String in ADDRESS_MARKS:
		var found: int = norm.find(mark, user_at)
		if found >= 0 and (mark_at < 0 or found < mark_at):
			mark_at = found
	if mark_at < 0:
		return -1
	var slash: int = norm.rfind("/", mark_at)
	return slash if slash > user_at else -1


static func _sensitive(line: String) -> bool:
	var low: String = line.to_lower().replace("user://", "").replace("app_userdata", "")
	var joined: String = low.replace("_", "").replace("-", "")
	for mark: String in MARKS:
		if joined.contains(mark):
			return true
	if _has_key_word(low) or _has_key_word(joined) or _has_address(line):
		return true
	return not line.trim_prefix("ERROR: ").begins_with(ENGINE_VERSION) and _has_long_run(line)


static func _has_key_word(low: String) -> bool:
	var start: int = -1
	for i: int in low.length() + 1:
		if i < low.length() and LETTERS.contains(low[i]):
			if start < 0:
				start = i
			continue
		if start >= 0:
			var word: String = low.substr(start, i - start)
			start = -1
			if HARMLESS.has(word):
				continue
			for key: String in KEYS:
				if word.begins_with(key) or word.ends_with(key):
					return true
	return false


static func _is_digit(c: String) -> bool:
	return DIGITS.contains(c)


static func _is_word(c: String) -> bool:
	return _is_digit(c) or c == "_" or LETTERS.contains(c.to_lower())


static func _has_long_run(line: String) -> bool:
	var start: int = 0
	var digit: bool = false
	for i: int in line.length() + 1:
		var c: String = line[i] if i < line.length() else " "
		if _is_word(c) or c == "+" or c == "=" or c == "-":
			digit = digit or _is_digit(c)
			continue
		if digit and i - start >= LONG_RUN and line.substr(start, MANGLED.length()) != MANGLED:
			return true
		start = i + 1
		digit = false
	return false


## IPv4 (four number groups) or IPv6 (`::`, or three colons, in a run of hex that is not part of a longer word).
static func _has_address(line: String) -> bool:
	var i: int = 0
	var n: int = line.length()
	while i < n:
		if not (HEX.contains(line[i]) or line[i] == ":" or line[i] == "."):
			i += 1
			continue
		var start: int = i
		while i < n and (HEX.contains(line[i]) or line[i] == ":" or line[i] == "."):
			i += 1
		var run: String = line.substr(start, i - start)
		if _has_ipv4(run):
			return true
		if (start > 0 and _is_word(line[start - 1])) or (i < n and _is_word(line[i])):
			continue
		if run.count(":") >= 3 or (run.contains("::") and run.replace(":", "").replace(".", "") != ""):
			return true
	return false


static func _has_ipv4(run: String) -> bool:
	for part: String in run.split(":"):
		var groups: int = 0
		for g: String in part.split("."):
			var number: bool = g.length() >= 1 and g.length() <= 3
			for i: int in g.length():
				number = number and _is_digit(g[i])
			groups = groups + 1 if number else 0
			if groups == 4:
				return true
	return false


## The last whole lines of `text` that fit in `max_bytes` of UTF-8.
static func tail(text: String, max_bytes: int) -> String:
	var bytes: PackedByteArray = text.to_utf8_buffer()
	if bytes.size() <= max_bytes:
		return text
	var from: int = bytes.size() - max_bytes
	var line: int = bytes.find(10, from - 1)
	if line >= 0 and line + 1 < bytes.size():
		from = line + 1
	while from < bytes.size() and (bytes[from] & 0xC0) == 0x80:   # never start inside a character
		from += 1
	return bytes.slice(from).get_string_from_utf8()
