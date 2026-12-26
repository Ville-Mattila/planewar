class_name FleetEnv extends RefCounted
## The match process's FleetManager settings (04 s9.1, s9.4, s13.1; NET-30), all from the environment the FleetAgent
## sets per process (NET-29, server-ops/RUNBOOK.md). Neither PW_FM_URL nor PW_PROCESS_TOKEN set = no FleetManager (the process stays POOLED with no
## allocation intake). A half or malformed setup sets `error`, which names the variable and never a value.

const ENV_URL: String = "PW_FM_URL"
const ENV_TOKEN: String = "PW_PROCESS_TOKEN"
const ENV_CONTROL_PORT: String = "PW_CONTROL_PORT"
const ENV_SPOOL_DIR: String = "PW_SPOOL_DIR"
const ENV_REPLAY_DIR: String = "PW_REPLAY_DIR"
const ENV_UPLOAD_URL: String = "PW_REPLAY_UPLOAD_URL"
const ENV_UPLOAD_TOKEN: String = "PW_REPLAY_UPLOAD_TOKEN"
const SPOOL_DIR_DEFAULT: String = "/var/lib/planewar/spool"
const REPLAY_DIR_DEFAULT: String = "/var/lib/planewar/replays"   ## 04 s13.1
const _LOOPBACK: PackedStringArray = ["127.0.0.1", "localhost"]

var url: String = ""                        ## FleetManager base URL, no trailing slash
var token: String = ""                      ## this process's bearer
var spool_dir: String = SPOOL_DIR_DEFAULT
var replay_dir: String = REPLAY_DIR_DEFAULT
var upload_url: String = ""                 ## "" = the finished replay stays in `replay_dir`
var upload_token: String = ""
var control_port: int = 0                   ## the loopback port to listen on; 0 = AllocListener.PORT_BASE + pool slot
var error: String = ""


func enabled() -> bool:
	return error.is_empty() and not url.is_empty()


## `values`: variable name -> value (absent or "" = unset).
static func parse(values: Dictionary) -> FleetEnv:
	var e: FleetEnv = FleetEnv.new()
	e.url = str(values.get(ENV_URL, "")).trim_suffix("/")
	e.token = str(values.get(ENV_TOKEN, ""))
	e.upload_url = str(values.get(ENV_UPLOAD_URL, "")).trim_suffix("/")
	e.upload_token = str(values.get(ENV_UPLOAD_TOKEN, ""))
	var spool: String = str(values.get(ENV_SPOOL_DIR, ""))
	var replays: String = str(values.get(ENV_REPLAY_DIR, ""))
	e.spool_dir = spool if not spool.is_empty() else SPOOL_DIR_DEFAULT
	e.replay_dir = replays if not replays.is_empty() else REPLAY_DIR_DEFAULT
	var port: String = str(values.get(ENV_CONTROL_PORT, ""))
	e.control_port = port.to_int() if port.is_valid_int() else 0
	if not port.is_empty() and (e.control_port < 1 or e.control_port > ServerFlags.PORT_MAX):
		e.error = "%s is not a port" % ENV_CONTROL_PORT
	elif e.url.is_empty() != e.token.is_empty():
		e.error = "%s and %s go together" % [ENV_URL, ENV_TOKEN]
	elif not e.url.is_empty() and not url_ok(e.url):
		e.error = "%s must be https (http only on loopback)" % ENV_URL
	elif not e.upload_url.is_empty() and not url_ok(e.upload_url):
		e.error = "%s must be https (http only on loopback)" % ENV_UPLOAD_URL
	elif not _header_safe(e.token):
		e.error = "%s has whitespace or control characters" % ENV_TOKEN
	elif not _header_safe(e.upload_token):
		e.error = "%s has whitespace or control characters" % ENV_UPLOAD_TOKEN
	return e


static func from_env() -> FleetEnv:
	var values: Dictionary = {}
	for name: String in [ENV_URL, ENV_TOKEN, ENV_CONTROL_PORT, ENV_SPOOL_DIR, ENV_REPLAY_DIR, ENV_UPLOAD_URL, ENV_UPLOAD_TOKEN]:
		values[name] = OS.get_environment(name)
	return parse(values)


## An https URL, or plain http to this machine (the bearer never crosses a network in the clear).
static func url_ok(u: String) -> bool:
	if u.begins_with("https://"):
		return u.length() > 8
	if not u.begins_with("http://"):
		return false
	return _LOOPBACK.has(u.substr(7).get_slice("/", 0).get_slice(":", 0))


static func _header_safe(s: String) -> bool:
	for i: int in s.length():
		var c: int = s.unicode_at(i)
		if c <= 32 or c >= 127:
			return false
	return true
