class_name TeamDetailCodec
## TEAM_DETAIL (0x92, channel 3, reliable; 04 s2.3, s3.7; R0 C2-05): msg_id u8, tick u32 (> 0), flags u8 (bit0 FULL),
## then six sections of `u8 count, entry[count]`: factories, orders, pads, supply, fields, players. Little-endian; the
## entry layouts are in team_detail/MODULE.md. `decode` validates the whole message before writing `out` and accepts
## only canonical bytes (every accepted message re-encodes to the same bytes); `encode` splits a change set above
## 1,200 B into several messages, FULL on the first only. Static, never throws.

const HEAD_BYTES: int = 6                  ## id, tick, flags
const NO_INDEX: int = 0xFFFF
const NO_KIND: int = 255                   ## head_kind / pending_kind / issuer / owner_slot "none"
const ORDER_HAS_POINT: int = 1
const ORDER_MORE_QUEUED: int = 2
const ORDER_FIXED_BYTES: int = 8
const EARLY_NONE: int = 0xFFFF
const QUEUE_MAX: int = 5                   ## production queue (04 s3.7)
const PAD_QUEUE_MAX: int = 16
const REPLENISH_MAX: int = 32
const FIELD_MAX: int = 1024
const SLOTS: int = 8
const PLAYER_BYTES: int = 11
const COUNT_MAX: int = 255


## The wire length of the entry of `section` starting at `at`, or -1 when it is truncated or has a bad value.
static func entry_size(section: int, b: PackedByteArray, at: int) -> int:
	match section:
		TeamDetailWire.FACTORIES:
			return _factory_size(b, at)
		TeamDetailWire.ORDERS:
			return _order_size(b, at)
		TeamDetailWire.PADS:
			return _pad_size(b, at)
		TeamDetailWire.SUPPLY:
			if at + 4 > b.size() or not _index_ok(b.decode_u16(at)) or b[at + 3] > 1:
				return -1
			return 4
		TeamDetailWire.FIELDS:
			return 3 if at + 3 <= b.size() and b.decode_u16(at) < FIELD_MAX else -1
		TeamDetailWire.PLAYERS:
			return PLAYER_BYTES if at + PLAYER_BYTES <= b.size() and b[at] < SLOTS else -1
	return -1


static func _index_ok(i: int) -> bool:
	return i < Roster.ENTITY_SLOTS


static func _index_or_none(i: int) -> bool:
	return i == NO_INDEX or i < Roster.ENTITY_SLOTS


static func _factory_size(b: PackedByteArray, at: int) -> int:
	if at + 3 > b.size() or not _index_ok(b.decode_u16(at)) or b[at + 2] > QUEUE_MAX:
		return -1
	var q: int = b[at + 2]
	var tail: int = at + 3 + 3 * q            # progress01, replenish_on, n_replenish
	if tail + 3 > b.size() or b[tail + 1] > 1 or b[tail + 2] > REPLENISH_MAX:
		return -1
	for k: int in q:
		var slot: int = b[at + 3 + 3 * k + 2]
		if slot >= SLOTS and slot != NO_KIND:
			return -1
	var size: int = tail + 3 + 3 * b[tail + 2] - at
	return size if at + size <= b.size() else -1


static func _order_size(b: PackedByteArray, at: int) -> int:
	if at + ORDER_FIXED_BYTES > b.size() or not _index_ok(b.decode_u16(at)):
		return -1
	var head: int = b[at + 2]
	var pend: int = b[at + 3]
	var issuer: int = b[at + 4]
	var flags: int = b[at + 5]
	if (head >= OrderSpec.KIND_COUNT and head != NO_KIND) or (pend >= OrderSpec.KIND_COUNT and pend != NO_KIND) \
			or (issuer >= SLOTS and issuer != NO_KIND) or flags > (ORDER_HAS_POINT | ORDER_MORE_QUEUED) \
			or not _index_or_none(b.decode_u16(at + 6)):
		return -1
	if (flags & ORDER_HAS_POINT) == 0:
		return ORDER_FIXED_BYTES
	var end: int = at + ORDER_FIXED_BYTES + Codec.POS_BYTES
	if end > b.size() or b.decode_u16(at + ORDER_FIXED_BYTES) >= Codec.CELL_COUNT:
		return -1
	return end - at


static func _pad_size(b: PackedByteArray, at: int) -> int:
	if at + 5 > b.size() or not _index_ok(b.decode_u16(at)) or not _index_or_none(b.decode_u16(at + 2)) \
			or b[at + 4] > PAD_QUEUE_MAX:
		return -1
	var size: int = 5 + 2 * b[at + 4]
	if at + size > b.size():
		return -1
	for k: int in b[at + 4]:
		if not _index_ok(b.decode_u16(at + 5 + 2 * k)):
			return -1
	return size


## Messages (each <= 1,200 B) holding every entry of `w` in section order; FULL (when `w.full`) on the first only. A
## FULL with no entries still gives one message; an empty delta gives none.
static func encode(w: TeamDetailWire) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var total: int = 0
	for s: int in TeamDetailWire.SECTIONS:
		total += w.count(s)
	if w.tick <= 0 or (total == 0 and not w.full):
		return out
	var msg: PackedByteArray = _head(w.tick, w.full)
	var open: int = 0                           # sections whose count byte is written
	var count_at: int = 0
	for s: int in TeamDetailWire.SECTIONS:
		while open <= s:
			count_at = msg.size()
			var _a: bool = msg.push_back(0)
			open += 1
		for k: int in w.count(s):
			var e: PackedByteArray = w.entry(s, k)
			var rest: int = TeamDetailWire.SECTIONS - open
			if msg.size() + e.size() + rest > Protocol.MAX_UNRELIABLE_BYTES or msg[count_at] == COUNT_MAX:
				out.append(_close(msg, open))
				msg = _head(w.tick, false)
				for _j: int in s + 1:
					count_at = msg.size()
					var _b: bool = msg.push_back(0)
			msg.append_array(e)
			msg[count_at] += 1
	out.append(_close(msg, open))
	return out


static func _head(tick: int, full: bool) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(HEAD_BYTES)
	b[0] = Protocol.TEAM_DETAIL
	b.encode_u32(1, tick)
	b[5] = Protocol.TEAM_DETAIL_FULL if full else 0
	return b


static func _close(msg: PackedByteArray, open: int) -> PackedByteArray:
	for _k: int in TeamDetailWire.SECTIONS - open:
		var _a: bool = msg.push_back(0)
	return msg


## True and `out` filled when `b` is one well-formed TEAM_DETAIL; otherwise false and `out` untouched.
static func decode(b: PackedByteArray, out: TeamDetailWire) -> bool:
	var sizes: PackedInt32Array = PackedInt32Array()
	if not _scan(b, sizes):
		return false
	out.clear()
	out.tick = b.decode_u32(1)
	out.full = b[5] == Protocol.TEAM_DETAIL_FULL
	var at: int = HEAD_BYTES
	var n: int = 0
	for s: int in TeamDetailWire.SECTIONS:
		var count: int = b[at]
		at += 1
		for _k: int in count:
			out.add(s, b.slice(at, at + sizes[n]))
			at += sizes[n]
			n += 1
	return true


# Validates the whole message and records every entry length.
static func _scan(b: PackedByteArray, sizes: PackedInt32Array) -> bool:
	if b.size() < HEAD_BYTES + TeamDetailWire.SECTIONS or b.size() > Protocol.max_bytes(Protocol.TEAM_DETAIL) \
			or b[0] != Protocol.TEAM_DETAIL or b.decode_u32(1) == 0 or (b[5] & ~Protocol.TEAM_DETAIL_FULL) != 0:
		return false
	var at: int = HEAD_BYTES
	for s: int in TeamDetailWire.SECTIONS:
		if at >= b.size():
			return false
		var count: int = b[at]
		at += 1
		for _k: int in count:
			var n: int = entry_size(s, b, at)
			if n < 0:
				return false
			var _a: bool = sizes.push_back(n)
			at += n
	return at == b.size()
