class_name ProductionManager extends RefCounted
## The Commander's production roster (05 s7.7, AI-26): each think of a handed-over bot slot the economy manager's roster
## rule (spending order: after the economy deficits, before Expansion; `EconomyManager`) calls `think`: the roster of the
## slot's tier row for the match's MatchArc (`BotProfileDef.rosters`, `ProductionParams`) is compared with the team's own
## counts (`EconomyCount.have`, units in the field or docked) and the class with the largest deficit fraction that is
## affordable (free Ore / Ice after its cost stay at the row's `ore_reserve` / `ice_reserve`) and whose factory stands with
## room in its queue (`roster_queue_max`, the queued items count toward the class) is PRODUCEd: one command per think.
## The Harvester entry belongs to the economy rule (`set_replenish`, 05 s7.5) and is not read. The sim is the judge of
## caps: a REJECTED_CAP (unit cap) rests the slot for `reject_cool_s`. Reads the team's counts and the factories' queues
## only (05 s7.1). S4: the per-slot rest tick (`write` / `read`).

const BYTES: int = PlayerTable.SLOTS * 4   ## `write`'s size

var prm: ProductionParams
var st_queued: PackedInt32Array = PackedInt32Array()      ## PRODUCE accepted, by slot (not S4)
var st_cap_rests: PackedInt32Array = PackedInt32Array()   ## unit-cap refusals that rested the slot, by slot (not S4)

var _queue_max: int = 0
var _rest_ticks: int = 0
var _rest: PackedInt32Array = PackedInt32Array()
var _q_id: int = 0                                      ## the factory whose queue `_q` holds (one SimView copy per factory per think)
var _q: PackedInt32Array = PackedInt32Array()


## `queue_max`: EconomyParams.roster_queue_max; `rest_ticks`: EconomyParams.reject_cool_ticks.
func _init(params: ProductionParams, queue_max: int, rest_ticks: int) -> void:
	prm = params
	_queue_max = queue_max
	_rest_ticks = rest_ticks
	var _r: Array[int] = [_rest.resize(PlayerTable.SLOTS), st_queued.resize(PlayerTable.SLOTS), st_cap_rests.resize(PlayerTable.SLOTS)]
	st_queued.fill(0)
	st_cap_rests.fill(0)
	reset()


func reset() -> void:
	_rest.fill(0)


## The roster entry (index into `prm.def` / `prm.want`) the slot's next PRODUCE would serve right now, -1 when none; reads
## no command and changes nothing (tests, the bot inspector). Same walk as `think`.
func pick(slot: int, tier: int, arc: int, tick: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float) -> int:
	if tick < _rest[slot]:
		return -1
	var row: int = ProductionParams.row_of(tier, arc)
	var tried: int = 0
	_q_id = 0
	for _p: int in prm.row_size[row]:
		var k: int = _best(row, tried, cnt)
		if k < 0:
			return -1
		tried |= 1 << (k - prm.row_start[row])
		if _ready(k, tier, v, cnt, free_ore, free_ice):
			return k
	return -1


## One think: at most one PRODUCE. Returns the Ore the accepted command cost (0.0: none went out).
func think(slot: int, tier: int, tick: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float, host: CommanderHost) -> float:
	if host.cmds_left <= 0 or tick < _rest[slot]:
		return 0.0
	var row: int = ProductionParams.row_of(tier, v.match_arc())
	var tried: int = 0
	_q_id = 0
	for _p: int in prm.row_size[row]:
		var k: int = _best(row, tried, cnt)
		if k < 0:
			return 0.0
		tried |= 1 << (k - prm.row_start[row])
		if not _ready(k, tier, v, cnt, free_ore, free_ice):
			continue
		var caps: int = host.st_by_code[CommandResult.Code.REJECTED_CAP]
		if host.produce(prm.def[k], 1) == OpeningBook.Out.DONE:
			st_queued[slot] += 1
			return prm.cost_ore[prm.def[k]]
		if host.st_by_code[CommandResult.Code.REJECTED_CAP] > caps:
			_rest[slot] = tick + _rest_ticks
			st_cap_rests[slot] += 1
			return 0.0
		if host.cmds_left <= 0:
			return 0.0
	return 0.0


# The untried roster entry of `row` with the largest deficit fraction (want - have) / want over the team's own counts; ties
# go to the earlier entry. -1 when every entry is tried or met. (Entries are at most 31 per row, `ProductionParams`.)
func _best(row: int, tried: int, cnt: EconomyCount) -> int:
	var s: int = prm.row_start[row]
	var best: int = -1
	var best_f: float = 0.0
	for j: int in prm.row_size[row]:
		if (tried & (1 << j)) != 0:
			continue
		var w: int = prm.want[s + j]
		var f: float = float(w - cnt.have[prm.def[s + j]]) / float(w)
		if f > best_f:
			best_f = f
			best = s + j
	return best


# Whether entry `k` can be queued now: its factory stands and has room, the queued items leave the deficit open, and the
# free funds after its base cost keep the tier's reserves.
func _ready(k: int, tier: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float) -> bool:
	var d: int = prm.def[k]
	var fd: int = prm.factory[d]
	if fd < 0 or cnt.first[fd] == 0:
		return false
	var t: int = clampi(tier, 0, ProductionParams.TIERS.size() - 1)
	if free_ore - prm.cost_ore[d] < prm.ore_reserve[t] or free_ice - prm.cost_ice[d] < prm.ice_reserve[t]:
		return false
	if _q_id != cnt.first[fd]:
		_q_id = cnt.first[fd]
		_q = v.production_queue(_q_id)
	if _q.size() >= _queue_max:
		return false
	var queued: int = 0
	for item: int in _q:
		queued += 1 if item == d else 0
	return cnt.have[d] + queued < prm.want[k]


func write(b: StreamPeerBuffer) -> void:
	for s: int in PlayerTable.SLOTS:
		b.put_32(_rest[s])


## False (state reset) when `b` holds fewer than BYTES.
func read(b: StreamPeerBuffer) -> bool:
	reset()
	if b.get_available_bytes() < BYTES:
		return false
	for s: int in PlayerTable.SLOTS:
		_rest[s] = b.get_32()
	return true
