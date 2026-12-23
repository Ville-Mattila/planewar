class_name JoinKeys extends RefCounted
## The per-region JoinToken HMAC keys of one match process (04 s11.1; NET-27), delivered by the FleetAgent through the
## environment and rotated every 24 h with a 1 h overlap: the process accepts CURRENT and, while the FleetAgent still
## sets it, PREVIOUS. A key is hex text of at least MIN_KEY_BYTES bytes. Any malformed value fails closed: `error` names
## the variable (never its value) and no key is usable.

const ENV_CURRENT: String = "PW_JOIN_KEY_CURRENT"
const ENV_PREVIOUS: String = "PW_JOIN_KEY_PREVIOUS"
const MIN_KEY_BYTES: int = 32

var current: PackedByteArray = PackedByteArray()
var previous: PackedByteArray = PackedByteArray()     ## empty = no overlap key
var error: String = ""


func ok() -> bool:
	return error.is_empty()


static func parse(current_hex: String, previous_hex: String) -> JoinKeys:
	var k: JoinKeys = JoinKeys.new()
	if current_hex.is_empty():
		k.error = "%s is not set" % ENV_CURRENT
		return k
	k.current = _key(current_hex)
	if k.current.is_empty():
		k.error = "%s is not hex of at least %d bytes" % [ENV_CURRENT, MIN_KEY_BYTES]
		return k
	if not previous_hex.is_empty():
		k.previous = _key(previous_hex)
		if k.previous.is_empty():
			k.current = PackedByteArray()
			k.error = "%s is not hex of at least %d bytes" % [ENV_PREVIOUS, MIN_KEY_BYTES]
	return k


static func from_env() -> JoinKeys:
	return parse(OS.get_environment(ENV_CURRENT), OS.get_environment(ENV_PREVIOUS))


static func _key(hex: String) -> PackedByteArray:
	if hex.length() % 2 != 0 or hex.length() < 2 * MIN_KEY_BYTES:
		return PackedByteArray()
	for i: int in hex.length():
		if not "0123456789abcdefABCDEF".contains(hex[i]):
			return PackedByteArray()
	return hex.hex_decode()
