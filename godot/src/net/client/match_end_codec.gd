class_name MatchEndCodec extends RefCounted
## The client's total decoder of the whole MATCH_END (04 s2.3; layout in server/match `MatchEndMsg`, the writer). It
## validates the whole message, then writes `out`; a rejected message leaves `out` as it was.

const NO_WINNER: int = 255
const TEAMS_MAX: int = 8
const PLAYERS_MAX: int = 8
const ROW_FIXED_BYTES: int = 44             ## up to and including medal_count
const PILOT_CLASSES: int = 5


static func decode(b: PackedByteArray, out: MatchEndInfo) -> bool:
	var head: PackedInt64Array = PackedInt64Array()
	if not SessionCodec.decode_match_end_head(b, head) or not _framed(b):
		return false
	out.winner_team = -1 if head[0] == NO_WINNER else int(head[0])
	out.reason = head[1]
	out.tick = head[2]
	out.result_hash = b.slice(SessionCodec.MATCH_END_HEAD_BYTES - Protocol.HASH_BYTES, SessionCodec.MATCH_END_HEAD_BYTES)
	var at: int = SessionCodec.MATCH_END_HEAD_BYTES
	out.structure_value = PackedInt32Array()
	for t: int in b[at]:
		var _a: bool = out.structure_value.push_back(b.decode_u32(at + 1 + 4 * t))
	at += 1 + 4 * b[at]
	var count: int = b[at]
	at += 1
	out.players = []
	for _k: int in count:
		out.players.append(_row(b, at))
		at += ROW_FIXED_BYTES + b[at + ROW_FIXED_BYTES - 1]
	return true


# True when the counts after the head describe exactly the bytes there are.
static func _framed(b: PackedByteArray) -> bool:
	var at: int = SessionCodec.MATCH_END_HEAD_BYTES
	if b.size() <= at or b[at] > TEAMS_MAX:
		return false
	at += 1 + 4 * b[at]
	if b.size() <= at or b[at] > PLAYERS_MAX:
		return false
	var count: int = b[at]
	at += 1
	for _k: int in count:
		if b.size() < at + ROW_FIXED_BYTES:
			return false
		at += ROW_FIXED_BYTES + b[at + ROW_FIXED_BYTES - 1]
	return b.size() == at


static func _row(b: PackedByteArray, at: int) -> MatchEndRow:
	var r: MatchEndRow = MatchEndRow.new()
	r.slot = b[at]
	r.score_pilot = b.decode_u32(at + 1)
	r.score_commander = b.decode_u32(at + 5)
	r.kills = b.decode_u16(at + 9)
	r.deaths = b.decode_u16(at + 11)
	r.structures_built = b.decode_u16(at + 13)
	r.structures_destroyed = b.decode_u16(at + 15)
	r.manual_landings = b.decode_u16(at + 17)
	r.sorties = b.decode_u16(at + 19)
	r.ore_mined = b.decode_u32(at + 21)
	r.ore_spent = b.decode_u32(at + 25)
	r.ice_delivered = b.decode_u32(at + 29)
	for c: int in PILOT_CLASSES:
		var _a: bool = r.pilot_time_s.push_back(b.decode_u16(at + 33 + 2 * c))
	r.medals = b.slice(at + ROW_FIXED_BYTES, at + ROW_FIXED_BYTES + b[at + ROW_FIXED_BYTES - 1])
	return r
