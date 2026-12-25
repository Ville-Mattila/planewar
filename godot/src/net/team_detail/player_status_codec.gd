class_name PlayerStatusCodec
## PLAYER_STATUS (0x8D, channel 0; 04 s2.3): id u8, slot u8 (0-7), status u8 (`Protocol.PlayerStatus`), grace_ticks
## u16, flags u8 (PSTATUS_AUTO_ECONOMY, PSTATUS_ADJUTANT_ON,
## PSTATUS_TEAM_OUT). Static, total: a bad message writes nothing.

const BYTES: int = 6
const SLOTS: int = 8
const FLAGS_MASK: int = 7


static func encode(slot: int, status: int, grace_ticks: int, flags: int) -> PackedByteArray:
	if slot < 0 or slot >= SLOTS or status < 0 or status > Protocol.PlayerStatus.ELIMINATED_COMMANDER \
			or grace_ticks < 0 or grace_ticks > 0xFFFF or (flags & ~FLAGS_MASK) != 0:
		return PackedByteArray()
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(BYTES)
	b[0] = Protocol.PLAYER_STATUS
	b[1] = slot
	b[2] = status
	b.encode_u16(3, grace_ticks)
	b[5] = flags
	return b


## `out` = [slot, status, grace_ticks, flags] when true.
static func decode(b: PackedByteArray, out: PackedInt32Array) -> bool:
	if b.size() != BYTES or b[0] != Protocol.PLAYER_STATUS or b[1] >= SLOTS \
			or b[2] > Protocol.PlayerStatus.ELIMINATED_COMMANDER or (b[5] & ~FLAGS_MASK) != 0:
		return false
	var _r: int = out.resize(4)
	out[0] = b[1]
	out[1] = b[2]
	out[2] = b.decode_u16(3)
	out[3] = b[5]
	return true
