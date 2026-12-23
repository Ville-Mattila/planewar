class_name MatchEndMsg extends RefCounted
## `MATCH_END` (0x8E, 04 s2.3, R0 C2-17) and its `result_hash` (04 s8), little-endian. Static; the server writes it, the
## client decodes the head with `SessionCodec.decode_match_end_head`.
## Layout: id u8, winner_team u8 (255 = none), reason u8 (`Protocol.MatchEndReason`), tick u32, result_hash 32,
## team_count u8, structure_value[team_count] u32, player_count u8, then per player: slot u8, score_pilot u32,
## score_commander u32, kills u16, deaths u16, structures_built u16, structures_destroyed u16, manual_landings u16,
## sorties u16, ore_mined u32, ore_spent u32, ice_delivered u32, pilot_time_s[5] u16, medal_count u8, medals[].
## result_hash = SHA-256 over: match_id (u8 length + UTF-8), tick u32, winner u8, then per player in slot order slot u8,
## score_pilot u32, score_commander u32.

const NO_WINNER: int = 255
const PLAYER_FIXED_BYTES: int = 44
const U16_MAX: int = 0xFFFF
const U32_MAX: int = 0xFFFFFFFF


static func result_hash(match_id: String, r: MatchResult) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	var id: PackedByteArray = match_id.to_utf8_buffer().slice(0, 255)
	b.put_u8(id.size())
	for byte: int in id:
		b.put_u8(byte)
	b.put_u32(r.tick)
	b.put_u8(_winner(r))
	for p: PlayerResult in r.players:
		b.put_u8(p.slot)
		b.put_u32(clampi(p.score_pilot, 0, U32_MAX))
		b.put_u32(clampi(p.score_commander, 0, U32_MAX))
	var ctx: HashingContext = HashingContext.new()
	var _s: Error = ctx.start(HashingContext.HASH_SHA256)
	var _u: Error = ctx.update(b.data_array)
	return ctx.finish()


## The message; medals are cut evenly when eight players' lists would not fit the 640 B limit.
static func encode(r: MatchResult, reason: int, team_count: int, hash_bytes: PackedByteArray) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(Protocol.MATCH_END)
	b.put_u8(_winner(r))
	b.put_u8(reason)
	b.put_u32(r.tick)
	var h: PackedByteArray = hash_bytes.duplicate()
	var _e: int = h.resize(Protocol.HASH_BYTES)
	var _d: Error = b.put_data(h)
	b.put_u8(team_count)
	for t: int in team_count:
		b.put_u32(clampi(r.structure_value[t] if t < r.structure_value.size() else 0, 0, U32_MAX))
	b.put_u8(r.players.size())
	var room: int = Protocol.max_bytes(Protocol.MATCH_END) - b.get_position() - PLAYER_FIXED_BYTES * r.players.size()
	var medals_max: int = mini(floori(float(room) / float(maxi(r.players.size(), 1))), 255)
	for p: PlayerResult in r.players:
		_put_player(b, p, medals_max)
	return b.data_array


static func _put_player(b: StreamPeerBuffer, p: PlayerResult, medals_max: int) -> void:
	b.put_u8(p.slot)
	b.put_u32(clampi(p.score_pilot, 0, U32_MAX))
	b.put_u32(clampi(p.score_commander, 0, U32_MAX))
	for v: int in [p.kills, p.deaths, p.structures_built, p.structures_destroyed, p.manual_landings, p.sorties]:
		b.put_u16(clampi(v, 0, U16_MAX))
	for v: int in [p.ore_mined, p.ore_spent, p.ice_delivered]:
		b.put_u32(clampi(v, 0, U32_MAX))
	for c: int in ScoreLedger.CLASS_COUNT:
		b.put_u16(clampi(p.pilot_time_s[c] if c < p.pilot_time_s.size() else 0, 0, U16_MAX))
	var n: int = mini(p.medals.size(), medals_max)
	b.put_u8(n)
	for k: int in n:
		b.put_u8(p.medals[k])


static func _winner(r: MatchResult) -> int:
	return r.winner_team if r.winner_team >= 0 else NO_WINNER
