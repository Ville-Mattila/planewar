class_name NetTow extends RefCounted
## The tow state a client can know (04 s3.7 `link` / `flags` rows; NET-63, R0 B.34 A-165, B.23 A-116): which ship tows which
## wreck, from TETHERED / UNTETHERED pairs (the wreck's WRECK_SALVAGED and DEATH also end a pair). Events carry the packet tick
## and are queued, then applied by `apply(render_tick)` in arrival order, so the pair changes on the tick the rendered snapshot
## shows (a wreck's flags bit 6 changes in the same tick). A pair lives only while both roster entries do: `on_remove(index)`
## (ROSTER_REMOVE) ends the pair of a removed wreck, drops its queued changes and voids the tow count of a removed ship, so
## the ending events the roster scope drops cannot leave a stale pair; re-entry falls back to wire bit 6 (the late joiner rule).
## Each index has an epoch bumped by every removal; a pair or count stores the epochs (and generations) it was made under.

const NONE: int = -1
const UNSEEN: int = -2                      ## paired, but the towing ship is not in this client's roster (event ref 0xFFFF)
const QUEUE_MAX: int = 512

var _roster: Roster
var _epoch: PackedInt32Array = PackedInt32Array()     ## per roster index: removals seen
var _ship_of: PackedInt32Array = PackedInt32Array()   ## per wreck index: ship index, NONE or UNSEEN
var _wreck_gen: PackedInt32Array = PackedInt32Array() ## the wreck's generation when paired
var _wreck_ep: PackedInt32Array = PackedInt32Array()  ## the wreck's epoch when paired
var _ship_gen: PackedInt32Array = PackedInt32Array()  ## the ship's generation when paired
var _ship_ep: PackedInt32Array = PackedInt32Array()   ## the ship's epoch when paired
var _count: PackedInt32Array = PackedInt32Array()     ## per ship index: wrecks paired with it
var _count_gen: PackedInt32Array = PackedInt32Array() ## generation `_count` is for
var _count_ep: PackedInt32Array = PackedInt32Array()  ## epoch `_count` is for
var _q_wreck: PackedInt32Array = PackedInt32Array()
var _q_ship: PackedInt32Array = PackedInt32Array()
var _q_on: PackedByteArray = PackedByteArray()
var _q_tick: PackedInt32Array = PackedInt32Array()
var _head: int = 0                                     ## first live queue entry (compacted when drained)


func _init(roster: Roster) -> void:
	_roster = roster
	var n: int = Roster.CAPACITY
	var e: int = _epoch.resize(n) | _ship_of.resize(n) | _wreck_gen.resize(n) | _wreck_ep.resize(n) | _ship_gen.resize(n)
	e |= _ship_ep.resize(n) | _count.resize(n) | _count_gen.resize(n) | _count_ep.resize(n)
	assert(e == OK)
	_epoch.fill(0)
	_ship_of.fill(NONE)
	_count_gen.fill(-1)


static func is_wreck_index(i: int) -> bool:
	return i >= EntityId.WRECK_SLOT_MIN and i < EntityId.WRECK_SLOT_END and i < Roster.CAPACITY


## Queues one tow change for wreck index `wreck`: on = TETHERED with ship index `ship` (any value outside the roster range,
## e.g. EventCodec.NONE_REF, = the ship is unknown), off = UNTETHERED / delivery / death; `at_tick` = the packet tick.
func queue(wreck: int, ship: int, on: bool, at_tick: int) -> void:
	if not is_wreck_index(wreck):
		return
	if _q_wreck.size() - _head >= QUEUE_MAX:
		_apply_one(_q_wreck[_head], _q_ship[_head], _q_on[_head])
		_head += 1
	var _a: bool = _q_wreck.push_back(wreck)
	var _b: bool = _q_ship.push_back(ship)
	var _c: bool = _q_on.push_back(1 if on else 0)
	var _d: bool = _q_tick.push_back(at_tick)


## Applies every queued change stamped at or before `render_tick`, in arrival order.
func apply(render_tick: float) -> void:
	while _head < _q_wreck.size() and float(_q_tick[_head]) <= render_tick:
		_apply_one(_q_wreck[_head], _q_ship[_head], _q_on[_head])
		_head += 1
	if _head > 0 and (_head >= _q_wreck.size() or _head >= QUEUE_MAX):
		_compact()


func _compact() -> void:
	_q_wreck = _q_wreck.slice(_head)
	_q_ship = _q_ship.slice(_head)
	_q_on = _q_on.slice(_head)
	_q_tick = _q_tick.slice(_head)
	_head = 0


## ROSTER_REMOVE of roster index `i`: a wreck's pair ends and its queued changes are dropped; a ship's count is voided.
func on_remove(i: int) -> void:
	if i < 0 or i >= Roster.CAPACITY:
		return
	if is_wreck_index(i):
		_end_pair(i)
		var k: int = _head
		while k < _q_wreck.size():
			if _q_wreck[k] == i:
				_q_on[k] = 2                        # dropped
			k += 1
	_epoch[i] += 1
	_count[i] = 0


func _end_pair(wreck: int) -> void:
	var cur: int = _ship_of[wreck]
	if cur >= 0 and _count_ep[cur] == _ship_ep[wreck] and _count_gen[cur] == _ship_gen[wreck] and _count[cur] > 0:
		_count[cur] -= 1
	_ship_of[wreck] = NONE


func _apply_one(wreck: int, ship: int, on: int) -> void:
	_end_pair(wreck)
	if on != 1 or not _roster.has(wreck):           # off, dropped, or a wreck this client no longer holds
		return
	_wreck_gen[wreck] = _roster.generation_of(wreck)
	_wreck_ep[wreck] = _epoch[wreck]
	if ship < 0 or ship >= Roster.ENTITY_SLOTS or not _roster.has(ship):
		_ship_of[wreck] = UNSEEN
		return
	var g: int = _roster.generation_of(ship)
	if _count_gen[ship] != g or _count_ep[ship] != _epoch[ship]:
		_count_gen[ship] = g
		_count_ep[ship] = _epoch[ship]
		_count[ship] = 0
	_count[ship] += 1
	_ship_of[wreck] = ship
	_ship_gen[wreck] = g
	_ship_ep[wreck] = _epoch[ship]


## Wreck index `w`: ship index of a live pair, UNSEEN (paired, ship not in the roster) or NONE.
func pair_of(w: int) -> int:
	if not is_wreck_index(w) or _ship_of[w] == NONE or not _roster.has(w) or _wreck_gen[w] != _roster.generation_of(w) \
			or _wreck_ep[w] != _epoch[w]:
		return NONE
	var s: int = _ship_of[w]
	if s >= 0 and (not _roster.has(s) or _ship_gen[w] != _roster.generation_of(s) or _ship_ep[w] != _epoch[s]):
		return UNSEEN
	return s


## Ship index `s` tows at least one wreck of a known pair.
func tows(s: int) -> bool:
	return s >= 0 and s < Roster.CAPACITY and _count[s] > 0 and _roster.has(s) and _count_gen[s] == _roster.generation_of(s) \
			and _count_ep[s] == _epoch[s]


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
