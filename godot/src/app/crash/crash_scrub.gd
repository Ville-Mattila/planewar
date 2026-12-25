class_name CrashScrub extends RefCounted
## Removes what could name a person or a device from a log tail before it leaves the machine (NET-41, 04 s9.3 "no
## PII"): user folder names, the OS user name, mail and IP addresses, ids, tokens and credential values. FleetManager
## scrubs again (server-ops/fleet-manager/src/crash.ts).

## PATTERNS[i] is replaced by REPLACEMENTS[i], in order. Two flat arrays: a typed const array of PackedStringArray
## pairs reads back as garbage in Godot 4.7.2.
const PATTERNS: PackedStringArray = [
	"(?i)((?:users|home)[\\\\/]+)[^\\\\/\\r\\n\"':]+",
	"[\\w.+-]+@[\\w-]+(?:\\.[\\w-]+)+",
	"eyJ[\\w-]+\\.[\\w-]+\\.[\\w-]+",
	"(?i)\\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\b",
	"(?i)\\b(token|secret|password|authorization|device_id|user_id|session_id|display_name)([\"']?\\s*[:=]\\s*[\"']?(?:bearer )?)[^\\s\"',}]+",
	"\\b(?:\\d{1,3}\\.){3}\\d{1,3}\\b",
	"(?i)(?<![\\w:])(?:[0-9a-f]{0,4}:){3,7}[0-9a-f]{0,4}(?![\\w:])",
	"(?i)(?<![\\w:])[0-9a-f]{1,4}::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4})*)?(?![\\w:])",
	"\\b(?=[\\w+-]*\\d)[A-Za-z0-9_+-]{32,}={0,2}",
]
const REPLACEMENTS: PackedStringArray = [
	"$1<user>", "<email>", "<token>", "<id>", "$1$2<redacted>", "<ip>", "<ip>", "<ip>", "<token>",
]
const MIN_NAME_CHARS: int = 3


## The names the OS knows the player by (environment only; never a device id).
static func os_user_names() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for key: String in ["USERNAME", "USER"]:
		var v: String = OS.get_environment(key)
		if v.length() >= MIN_NAME_CHARS:
			var _a: bool = out.append(v)
	return out


static func scrub(text: String, names: PackedStringArray = PackedStringArray()) -> String:
	var out: String = text
	for i: int in PATTERNS.size():
		out = RegEx.create_from_string(PATTERNS[i]).sub(out, REPLACEMENTS[i], true)
	for name: String in names:
		out = out.replacen(name, "<user>")
	return out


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
