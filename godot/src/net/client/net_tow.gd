class_name NetTow extends RefCounted
## The tow state a client can know (04 s3.7 `link` / `flags` rows; NET-63, R0 B.34 A-165, B.23 A-116): which ship tows which
## wreck, from TETHERED / UNTETHERED pairs (the wreck's WRECK_SALVAGED and DEATH also end a pair). Events carry the packet tick
## and are queued, then applied by `apply(render_tick)` in arrival order, so the pair changes on the tick the rendered snapshot
## shows (a wreck's flags bit 6 changes in the same tick). Per roster index (wrecks: ship / generations; ships: tow count with
## the generation it was counted for). A pair whose wreck or ship generation has since changed reads as no pair.

const NONE: int = -1
const UNSEEN: int = -2                      ## paired, but the towing ship is not in this client's roster (event ref 0xFFFF)
const QUEUE_MAX: int = 512

var _roster: Roster
var _ship_of: PackedInt32Array = PackedInt32Array()   ## per wreck index: ship index, NONE or UNSEEN
var _wreck_gen: PackedInt32Array = PackedInt32Array() ## the wreck's generation when paired
var _ship_gen: PackedInt32Array = PackedInt32Array()  ## the ship's generation when paired
var _count: PackedInt32Array = PackedInt32Array()     ## per ship index: wrecks paired with it
var _count_gen: PackedInt32Array = PackedInt32Array() ## generation `_count` is for
var _q_wreck: PackedInt32Array = PackedInt32Array()
var _q_ship: PackedInt32Array = PackedInt32Array()
var _q_on: PackedByteArray = PackedByteArray()
var _q_tick: PackedInt32Array = PackedInt32Array()


func _init(roster: Roster) -> void:
	_roster = roster
	var n: int = Roster.CAPACITY
	var e: int = _ship_of.resize(n) | _wreck_gen.resize(n) | _ship_gen.resize(n) | _count.resize(n) | _count_gen.resize(n)
	assert(e == OK)
	_ship_of.fill(NONE)
	_count_gen.fill(-1)


static func is_wreck_index(i: int) -> bool:
	return i >= EntityId.WRECK_SLOT_MIN and i < EntityId.WRECK_SLOT_END and i < Roster.CAPACITY


## Queues one tow change for wreck index `wreck`: on = TETHERED with ship index `ship` (any value outside the roster range,
## e.g. EventCodec.NONE_REF, = the ship is unknown), off = UNTETHERED / delivery / death; `at_tick` = the packet tick.
func queue(wreck: int, ship: int, on: bool, at_tick: int) -> void:
	if not is_wreck_index(wreck):
		return
	if _q_wreck.size() >= QUEUE_MAX:
		_apply_one(_q_wreck[0], _q_ship[0], _q_on[0] != 0)
		_pop(1)
	var _a: bool = _q_wreck.push_back(wreck)
	var _b: bool = _q_ship.push_back(ship)
	var _c: bool = _q_on.push_back(1 if on else 0)
	var _d: bool = _q_tick.push_back(at_tick)


## Applies every queued change stamped at or before `render_tick`, in arrival order.
func apply(render_tick: float) -> void:
	var n: int = 0
	while n < _q_wreck.size() and float(_q_tick[n]) <= render_tick:
		_apply_one(_q_wreck[n], _q_ship[n], _q_on[n] != 0)
		n += 1
	if n > 0:
		_pop(n)


func _pop(n: int) -> void:
	_q_wreck = _q_wreck.slice(n)
	_q_ship = _q_ship.slice(n)
	_q_on = _q_on.slice(n)
	_q_tick = _q_tick.slice(n)


func _apply_one(wreck: int, ship: int, on: bool) -> void:
	var cur: int = _ship_of[wreck]
	if cur >= 0 and _count_gen[cur] == _ship_gen[wreck] and _count[cur] > 0:
		_count[cur] -= 1
	_ship_of[wreck] = NONE
	if not on:
		return
	_wreck_gen[wreck] = _roster.generation_of(wreck)
	if ship < 0 or ship >= Roster.ENTITY_SLOTS or not _roster.has(ship):
		_ship_of[wreck] = UNSEEN
		return
	var g: int = _roster.generation_of(ship)
	if _count_gen[ship] != g:
		_count_gen[ship] = g
		_count[ship] = 0
	_count[ship] += 1
	_ship_of[wreck] = ship
	_ship_gen[wreck] = g


## Wreck index `w`: ship index of a live pair, UNSEEN (paired, ship not in the roster) or NONE.
func pair_of(w: int) -> int:
	if not is_wreck_index(w) or _ship_of[w] == NONE or not _roster.has(w) or _wreck_gen[w] != _roster.generation_of(w):
		return NONE
	var s: int = _ship_of[w]
	if s >= 0 and (not _roster.has(s) or _ship_gen[w] != _roster.generation_of(s)):
		return UNSEEN
	return s


## Ship index `s` tows at least one wreck of a known pair.
func tows(s: int) -> bool:
	return s >= 0 and s < Roster.CAPACITY and _count[s] > 0 and _roster.has(s) and _count_gen[s] == _roster.generation_of(s)


## SimView.flags F_TETHERED for roster index `i` whose wire flags byte is `flag_b`: a ship is TETHERED only from known pairs
## (never from bit 6, which also means "carries cargo"); a wreck from its pair or, for a late joiner, from bit 6.
func tethered(i: int, flag_b: int) -> bool:
	if is_wreck_index(i):
		return pair_of(i) != NONE or (flag_b & Codec.FLAG_CLASS_BIT) != 0
	return tows(i)


## True when `link` of wreck index `w` is not known: a towed wreck (bit 6) whose ship is not known.
func link_unknown(w: int, flag_b: int) -> bool:
	var s: int = pair_of(w)
	return s < 0 and (s == UNSEEN or (flag_b & Codec.FLAG_CLASS_BIT) != 0)
