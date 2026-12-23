class_name LobbyState extends RefCounted
## The doctrine pick's two messages (R0 C2-16; 04 s2.3, s8; NET-46), little-endian, with one decoded LOBBY_STATE as its
## data. DOCTRINE_PICK (0x0D): id, doctrine u8 (index into doctrines.json), lock u8 (0 provisional, 1 locked). LOBBY_STATE
## (0x93): id, flags u8 (bit0 REVEALED), countdown_ticks u16, slot_count u8, then per slot: slot u8, flags u8 (LOCKED,
## AUTO_ECONOMY, CONNECTED, BOT), doctrine u8 (255 until REVEALED in a blind pick). Decoders are total: false, nothing
## written.

const NOT_STARTED: int = 0xFFFF              ## countdown_ticks before the window opens (not every human is here yet)
const PICK_BYTES: int = 3
const HEAD_BYTES: int = 5
const ENTRY_BYTES: int = 3
const SLOTS_MAX: int = 8
const SLOT_FLAG_MASK: int = 0x0F

var revealed: bool = false
var countdown_ticks: int = NOT_STARTED
var slot: PackedInt32Array = PackedInt32Array()
var flags: PackedInt32Array = PackedInt32Array()      ## Protocol.LOBBY_SLOT_*
var doctrine: PackedInt32Array = PackedInt32Array()   ## Protocol.DOCTRINE_HIDDEN until shown


func add(p_slot: int, p_flags: int, p_doctrine: int) -> void:
	var _a: bool = slot.push_back(p_slot)
	var _b: bool = flags.push_back(p_flags)
	var _c: bool = doctrine.push_back(p_doctrine)


## Entry index of player `p_slot`, -1 when the state does not list it.
func index_of(p_slot: int) -> int:
	return slot.find(p_slot)


## Empty on a doctrine outside 0..254.
static func encode_pick(p_doctrine: int, lock: bool) -> PackedByteArray:
	if p_doctrine < 0 or p_doctrine >= Protocol.DOCTRINE_HIDDEN:
		return PackedByteArray()
	return PackedByteArray([Protocol.DOCTRINE_PICK, p_doctrine, 1 if lock else 0])


## out = [doctrine, lock 0/1].
static func decode_pick(b: PackedByteArray, out: PackedInt64Array) -> bool:
	if b.size() != PICK_BYTES or b[0] != Protocol.DOCTRINE_PICK or b[1] >= Protocol.DOCTRINE_HIDDEN or b[2] > 1:
		return false
	var _r: int = out.resize(2)
	out[0] = b[1]
	out[1] = b[2]
	return true


## Empty when the state lists more than 8 slots.
static func encode(s: LobbyState) -> PackedByteArray:
	var n: int = s.slot.size()
	if n > SLOTS_MAX:
		return PackedByteArray()
	var b: PackedByteArray = PackedByteArray([Protocol.LOBBY_STATE, Protocol.LOBBY_REVEALED if s.revealed else 0, 0, 0, n])
	b.encode_u16(2, s.countdown_ticks & 0xFFFF)
	for k: int in n:
		b.append_array(PackedByteArray([s.slot[k], s.flags[k], s.doctrine[k]]))
	return b


static func decode(b: PackedByteArray, out: LobbyState) -> bool:
	if b.size() < HEAD_BYTES or b[0] != Protocol.LOBBY_STATE or b[1] > Protocol.LOBBY_REVEALED or b[4] > SLOTS_MAX \
			or b.size() != HEAD_BYTES + ENTRY_BYTES * b[4]:
		return false
	var seen: int = 0
	for k: int in b[4]:
		var at: int = HEAD_BYTES + ENTRY_BYTES * k
		if b[at] >= SLOTS_MAX or b[at + 1] > SLOT_FLAG_MASK or (seen & (1 << b[at])) != 0:
			return false
		seen |= 1 << b[at]
	out.revealed = b[1] == Protocol.LOBBY_REVEALED
	out.countdown_ticks = b.decode_u16(2)
	out.slot.clear()
	out.flags.clear()
	out.doctrine.clear()
	for k: int in b[4]:
		var at: int = HEAD_BYTES + ENTRY_BYTES * k
		out.add(b[at], b[at + 1], b[at + 2])
	return true
