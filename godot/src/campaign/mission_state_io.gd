class_name MissionStateIo extends RefCounted
## The saved bytes of a `MissionRuntime` (GD-64, R0 B.41 A-196 (4)): objective and fail states with their evaluator scratch, the
## result, fired triggers, undrained dialogue, assists, the clock, the camera tiers seen and the previous-tick snapshot. Not
## saved: the mission, the sink, the def resolver and the features, which the host hands over again. Layout: FORMAT u8, SHA-256 of
## the body (32 bytes), body = `var_to_bytes` of one Array that opens with the mission id and the objective and fail counts.
## No migration: other FORMATs, other missions and any altered byte are refused.

const FORMAT: int = 2
const _HEAD: int = 33
const _STATE: PackedStringArray = ["status", "progress", "done_at_s", "count", "index", "acc_s", "phase", "seen"]
const _CTX: PackedStringArray = ["t_s", "team", "teams", "camera_tier", "tiers_seen", "stock", "prev_stock", "has_prev",
		"marks"]
const _SNAP: PackedStringArray = ["info", "poss", "cargo", "prev_cargo", "ids", "gone"]
const _RUN: PackedStringArray = ["_result", "_lost_by", "_started", "_fired", "_dialogue", "_assists"]


static func write(rt: MissionRuntime) -> PackedByteArray:
	var body: Array = [String(rt._mission.id), rt._objectives.size(), rt._fails.size(), _read_fields(rt, _RUN), _read_fields(rt._ctx, _CTX),
			_read_fields(rt._ctx.snap, _SNAP)]
	for st: ObjectiveState in rt._objectives:
		body.append(_read_fields(st, _STATE))
	for st: ObjectiveState in rt._fails:
		body.append(_read_fields(st, _STATE))
	var raw: PackedByteArray = var_to_bytes(body)
	var out: PackedByteArray = PackedByteArray([FORMAT])
	out.append_array(_hash(raw))
	out.append_array(raw)
	return out


## False, with `rt` untouched, for bytes that are not a state of this mission written by this FORMAT.
static func read(rt: MissionRuntime, bytes: PackedByteArray) -> bool:
	if rt._load_error != "" or bytes.size() <= _HEAD or bytes[0] != FORMAT:
		return false
	var raw: PackedByteArray = bytes.slice(_HEAD)
	if _hash(raw) != bytes.slice(1, _HEAD):
		return false
	var parsed: Variant = bytes_to_var(raw)   # the hash passed: these are bytes `write` made
	if typeof(parsed) != TYPE_ARRAY:
		return false
	var body: Array = parsed
	var n: int = rt._objectives.size()
	if body.size() != 6 + n + rt._fails.size() or body[0] != String(rt._mission.id) or body[1] != n or body[2] != rt._fails.size():
		return false
	_write_fields(rt, _RUN, body[3])
	_write_fields(rt._ctx, _CTX, body[4])
	_write_fields(rt._ctx.snap, _SNAP, body[5])
	for i: int in n:
		_write_fields(rt._objectives[i], _STATE, body[6 + i])
	for i: int in rt._fails.size():
		_write_fields(rt._fails[i], _STATE, body[6 + n + i])
	rt._ctx.pilot_assist = rt._assists.has("pilot")
	return true


static func _read_fields(o: Object, names: PackedStringArray) -> Array:
	var out: Array = []
	for n: String in names:
		out.append(o.get(n))
	return out


static func _write_fields(o: Object, names: PackedStringArray, from: Variant) -> void:
	var values: Array = from
	for i: int in names.size():
		o.set(names[i], values[i])


static func _hash(raw: PackedByteArray) -> PackedByteArray:
	var c: HashingContext = HashingContext.new()
	var _e: int = c.start(HashingContext.HASH_SHA256)
	_e = c.update(raw)
	return c.finish()
