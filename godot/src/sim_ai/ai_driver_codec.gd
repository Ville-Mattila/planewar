class_name AiDriverCodec
## The S4 bytes of `AiDriver` (split out of it, AI-59; FORMAT 4, R0 B.41 A-198): FORMAT u8, body size u32, `hash(body)` u32,
## then the body: flags, registration counter, bot table, RNG state, and the four length-prefixed sections `SECTIONS`:
## AiState, TeamIntel, bot brain, Adjutant. A section that has nothing to say is written with length 0, so a legally empty
## one is told from one that was cut off. `read` is all or nothing: the size, the digest and every section must be accepted
## and the body used to its last byte, else false. Only wholly empty bytes are a fresh state (a world saved without a
## hook's bytes).

const FORMAT: int = 4                   ## 4: AI-59 the size + digest header, the Adjutant section always written; 3 and older are refused
const HEADER_BYTES: int = 9
const SECTIONS: PackedStringArray = ["state", "intel", "bot_brain", "adjutant"]


static func write(d: AiDriver) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8((1 if d._offline else 0) | (2 if d._rung1 else 0))
	b.put_32(d._reg_counter)
	d._bots_t.write(b)
	var _e: Error = b.put_data(d._rng.state())
	_put(b, d.state.serialize())
	_put(b, d._intel.serialize() if d._intel != null else PackedByteArray())
	_put(b, d._bot_brain.serialize() if d._bot_brain != null else PackedByteArray())
	_put(b, d._adj.serialize() if d._adj != null else PackedByteArray())
	return pack(b.data_array)


## `body` behind its header (tests repack an edited body with it).
static func pack(body: PackedByteArray) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	b.put_u32(body.size())
	b.put_u32(hash(body))
	var _e: Error = b.put_data(body)
	return b.data_array


## Resets `d`'s restorable state, then restores `bytes`. False (refused): `d` is left reset, never partly restored.
static func read(d: AiDriver, bytes: PackedByteArray) -> bool:
	var teams: int = 0
	for t: int in PlayerTable.TEAMS:
		teams |= (1 << t) if d._intel != null and d._intel.tracked(t) else 0
	_reset(d, teams)
	if bytes.is_empty():
		return true
	if bytes.size() < HEADER_BYTES or bytes[0] != FORMAT or bytes.decode_u32(1) != bytes.size() - HEADER_BYTES:
		return false
	var body: PackedByteArray = bytes.slice(HEADER_BYTES)
	if bytes.decode_u32(5) != hash(body):
		return false
	var fresh: PackedByteArray = d._rng.state()
	if _read_body(d, body):
		return true
	_reset(d, teams)
	d._bind_rng(Rng.from_state(fresh))
	return false


static func _read_body(d: AiDriver, body: PackedByteArray) -> bool:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = body
	var flags: int = b.get_u8()
	var counter: int = b.get_32()
	if not d._bots_t.read(b) or b.get_available_bytes() < Rng.STATE_BYTES:
		return false
	var at: int = b.get_position()
	d._bind_rng(Rng.from_state(body.slice(at, at + Rng.STATE_BYTES)))
	at += Rng.STATE_BYTES
	var parts: Array[PackedByteArray] = []
	for _k: int in SECTIONS.size():
		if at + 4 > body.size() or at + 4 + body.decode_u32(at) > body.size():
			return false
		var n: int = body.decode_u32(at)
		parts.append(body.slice(at + 4, at + 4 + n))
		at += 4 + n
	if at != body.size() or parts[0].is_empty() or not d.state.deserialize(parts[0]):
		return false
	if (d._intel != null and not d._intel.deserialize(parts[1])) or (d._bot_brain != null and not d._bot_brain.deserialize(parts[2])) \
			or (d._adj != null and not d._adj.deserialize(parts[3])):
		return false
	d._offline = (flags & 1) != 0
	d._rung1 = (flags & 2) != 0
	d._reg_counter = counter
	for s: int in d.state.capacity:
		if d.state.cls[s] != AiState.NO_CLASS:
			var _ok: bool = d._batches[d.state.cls[s]].add(d.state.eid[s])
	return true


# Nothing registered, no bot, every section fresh. The session's configuration (brains, tables, periods, profile flags, the
# tracked `teams`) and the RNG stay.
static func _reset(d: AiDriver, teams: int) -> void:
	for ab: AiBatch in d._batches:
		ab.ids.clear()
		ab.due.clear()
	var none: PackedByteArray = PackedByteArray()
	if d._intel != null:
		var _i: bool = d._intel.deserialize(none)
		for t: int in PlayerTable.TEAMS:
			d._intel.track(t, (teams & (1 << t)) != 0)
	var _b: bool = d._bot_brain == null or d._bot_brain.deserialize(none)
	var _a: bool = d._adj == null or d._adj.deserialize(none)
	var _s: bool = d.state.deserialize(none)
	d._bots_t.slot.clear()
	d._bots_t.tier.clear()
	d._reg_counter = 0


static func _put(b: StreamPeerBuffer, section: PackedByteArray) -> void:
	b.put_u32(section.size())
	var _e: Error = b.put_data(section)
