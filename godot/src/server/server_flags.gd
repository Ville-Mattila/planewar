class_name ServerFlags extends RefCounted
## Command-line flags of the headless match process (04 s7, s9.2, s12.2; NET-15):
## `--role server --pool-slot N [--enet-port P] [--ws-port P]`, each value as the next argument or `--flag=value`.
## FleetAgent starts one process per pool slot (6 match slots + spare = 0-6); the listener ports default to the 04 s12.2
## plan: ENet UDP 30000 + N, WebSocket on loopback 31000 + N (Caddy proxies `/m/<slot>` to it). A port of 0 disables
## that listener (an ENet-only LAN host, a test). Unknown flags are an error, so a typo never starts a silent default.

const ROLE_SERVER: StringName = &"server"
const POOL_SLOTS: int = 7
const ENET_PORT_BASE: int = 30000
const WS_PORT_BASE: int = 31000
const PORT_MAX: int = 65535

var role: StringName = &""
var pool_slot: int = -1
var enet_port: int = -1                     ## -1 until parsed: then the flag or ENET_PORT_BASE + pool_slot
var ws_port: int = -1
var error: String = ""


func ok() -> bool:
	return error.is_empty()


## Parses `args` (the user arguments after `--`, or `from_role` of the engine's list). Never throws; `error` names the
## first problem (unknown flag, stray value, missing value, out-of-range integer, missing --role / --pool-slot).
static func parse(args: PackedStringArray) -> ServerFlags:
	var f: ServerFlags = ServerFlags.new()
	var i: int = 0
	while i < args.size() and f.ok():
		var a: String = args[i]
		var key: String = a
		var value: String = ""
		var inline: bool = a.contains("=")
		if inline:
			key = a.get_slice("=", 0)
			value = a.substr(key.length() + 1)
		if not key.begins_with("--"):
			f.error = "unexpected argument '%s'" % a
			break
		if not inline:
			if i + 1 >= args.size():
				f.error = "missing value for %s" % key
				break
			value = args[i + 1]
			i += 1
		f._set_flag(key, value)
		i += 1
	if f.ok():
		f._finish()
	return f


## The arguments from the first `--role` on (FleetAgent passes the flags after the engine's own, without `--`); empty
## when there is no `--role`.
static func from_role(all_args: PackedStringArray) -> PackedStringArray:
	for i: int in all_args.size():
		if all_args[i] == "--role" or all_args[i].begins_with("--role="):
			return all_args.slice(i)
	return PackedStringArray()


func _set_flag(key: String, value: String) -> void:
	match key:
		"--role":
			role = StringName(value)
		"--pool-slot":
			pool_slot = _int(value, 0, POOL_SLOTS - 1, key)
		"--enet-port":
			enet_port = _int(value, 0, PORT_MAX, key)
		"--ws-port":
			ws_port = _int(value, 0, PORT_MAX, key)
		_:
			error = "unknown flag %s" % key


func _int(value: String, lo: int, hi: int, key: String) -> int:
	if not value.is_valid_int() or value.to_int() < lo or value.to_int() > hi:
		error = "%s wants an integer %d-%d, got '%s'" % [key, lo, hi, value]
		return -1
	return value.to_int()


func _finish() -> void:
	if role != ROLE_SERVER:
		error = "--role server is required (got '%s')" % role
	elif pool_slot < 0:
		error = "--pool-slot is required"
	else:
		if enet_port < 0:
			enet_port = ENET_PORT_BASE + pool_slot
		if ws_port < 0:
			ws_port = WS_PORT_BASE + pool_slot
		if enet_port != 0 and enet_port == ws_port:
			error = "--enet-port and --ws-port must differ"
