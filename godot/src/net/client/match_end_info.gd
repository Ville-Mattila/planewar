class_name MatchEndInfo extends RefCounted
## One decoded MATCH_END (0x8E, 04 s2.3, R0 C2-17; NET-46 reads the per-player tail). Parallel arrays in the message's
## player order; the layout is `server/match/match_end_msg.gd`'s. `decode` is total: null on any malformation.

const HEAD_BYTES: int = 40                  ## id, winner, reason, tick u32, result_hash 32, team_count
const PLAYER_FIXED_BYTES: int = 44
const NO_WINNER: int = 255
const CLASSES: int = 5                      ## pilot_time_s entries: dart, lancer, bomber, scout, hauler

var winner_team: int = -1                   ## -1 = none
var reason: int = 0                         ## Protocol.MatchEndReason
var tick: int = 0
var result_hash: PackedByteArray = PackedByteArray()
var structure_value: PackedInt64Array = PackedInt64Array()   ## per team
var slot: PackedInt32Array = PackedInt32Array()
var score_pilot: PackedInt64Array = PackedInt64Array()
var score_commander: PackedInt64Array = PackedInt64Array()
var kills: PackedInt32Array = PackedInt32Array()
var deaths: PackedInt32Array = PackedInt32Array()
var structures_built: PackedInt32Array = PackedInt32Array()
var structures_destroyed: PackedInt32Array = PackedInt32Array()
var manual_landings: PackedInt32Array = PackedInt32Array()
var sorties: PackedInt32Array = PackedInt32Array()
var ore_mined: PackedInt64Array = PackedInt64Array()
var ore_spent: PackedInt64Array = PackedInt64Array()
var ice_delivered: PackedInt64Array = PackedInt64Array()
var pilot_time_s: PackedInt32Array = PackedInt32Array()     ## CLASSES values per player
var medals: Array[PackedByteArray] = []


func player_count() -> int:
	return slot.size()


static func decode(b: PackedByteArray) -> MatchEndInfo:
	if not _valid(b):
		return null
	var m: MatchEndInfo = MatchEndInfo.new()
	m.winner_team = -1 if b[1] == NO_WINNER else b[1]
	m.reason = b[2]
	m.tick = b.decode_u32(3)
	m.result_hash = b.slice(7, 7 + Protocol.HASH_BYTES)
	var teams: int = b[HEAD_BYTES - 1]
	for t: int in teams:
		var _a: bool = m.structure_value.push_back(b.decode_u32(HEAD_BYTES + 4 * t))
	var at: int = HEAD_BYTES + 4 * teams
	var n: int = b[at]
	at += 1
	for _k: int in n:
		at = m._read_player(b, at)
	return m


static func _valid(b: PackedByteArray) -> bool:
	if b.size() < HEAD_BYTES + 1 or b.size() > Protocol.max_bytes(Protocol.MATCH_END) or b[0] != Protocol.MATCH_END \
			or b[2] >= Protocol.MatchEndReason.size():
		return false
	var at: int = HEAD_BYTES + 4 * b[HEAD_BYTES - 1]
	if at + 1 > b.size():
		return false
	var n: int = b[at]
	at += 1
	for _k: int in n:
		if at + PLAYER_FIXED_BYTES > b.size():
			return false
		at += PLAYER_FIXED_BYTES + b[at + PLAYER_FIXED_BYTES - 1]
	return at == b.size()


func _read_player(b: PackedByteArray, at: int) -> int:
	var _a: bool = slot.push_back(b[at])
	_a = score_pilot.push_back(b.decode_u32(at + 1))
	_a = score_commander.push_back(b.decode_u32(at + 5))
	_a = kills.push_back(b.decode_u16(at + 9))
	_a = deaths.push_back(b.decode_u16(at + 11))
	_a = structures_built.push_back(b.decode_u16(at + 13))
	_a = structures_destroyed.push_back(b.decode_u16(at + 15))
	_a = manual_landings.push_back(b.decode_u16(at + 17))
	_a = sorties.push_back(b.decode_u16(at + 19))
	_a = ore_mined.push_back(b.decode_u32(at + 21))
	_a = ore_spent.push_back(b.decode_u32(at + 25))
	_a = ice_delivered.push_back(b.decode_u32(at + 29))
	for c: int in CLASSES:
		_a = pilot_time_s.push_back(b.decode_u16(at + 33 + 2 * c))
	var count: int = b[at + PLAYER_FIXED_BYTES - 1]
	medals.append(b.slice(at + PLAYER_FIXED_BYTES, at + PLAYER_FIXED_BYTES + count))
	return at + PLAYER_FIXED_BYTES + count
