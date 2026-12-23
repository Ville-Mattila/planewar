class_name MilitaryManager extends RefCounted
## 05 s7.6 military manager of the Commander bot (AI-27): one instance serves every bot slot of a session. Each think
## of a slot (`think`, after the opening book, on the same command cap) it rebuilds the slot's `ForcePool`, steps its
## squads (`SquadRunner`), then, once the book has handed over (or a book `raid` step asked for one): the defence
## response every `defence_period_s`; every `raid_period_s` while the slot runs fewer than `concurrent_squads` squads,
## a launch turn: a siege when one is due (MatchArc EXPAND on, `siege_period_s` after the last, one at a time; a due siege short of
## free units holds the raids up to `siege_hold_s`), else a raid; and the muster
## (05 s7.7 stand-in until AI-26's rosters) every `muster_period_s`. Reads only the team's `Perception` / `ThreatMap`
## and `SimView` reads of own entities (05 s7.1). S4: the squads and the per-slot clocks (`serialize`).

const FORMAT: int = 1
const NO_REQUEST: int = -2          ## `_req_def`: no book raid pending (-1: one pending for any target def)

var prm: MilitaryParams
var runner: SquadRunner
var raids: RaidPlanner
var sieges: SiegePlanner
var pool: ForcePool
## Counters by player slot (not S4 state): raids and sieges launched, squads that reached STRIKE by kind, aborts (all;
## the ones fired in STRIKE, the rest fired in INGRESS), muster PRODUCE commands accepted, defence GUARD commands accepted.
var st_raids: PackedInt32Array = PackedInt32Array()
var st_sieges: PackedInt32Array = PackedInt32Array()
var st_raid_strikes: PackedInt32Array = PackedInt32Array()
var st_siege_strikes: PackedInt32Array = PackedInt32Array()
var st_aborts: PackedInt32Array = PackedInt32Array()
var st_aborts_strike: PackedInt32Array = PackedInt32Array()
var st_musters: PackedInt32Array = PackedInt32Array()
var st_guards: PackedInt32Array = PackedInt32Array()

var reserved: PackedInt32Array = PackedInt32Array()   ## AI-34: units a campaign script holds (set before each `think`)

var _sites: MapSites
var _lock_ticks: int = 0
var _squads: Array[Squad] = []
var _next_raid: PackedInt32Array = PackedInt32Array()
var _next_siege: PackedInt32Array = PackedInt32Array()
var _next_muster: PackedInt32Array = PackedInt32Array()
var _next_defence: PackedInt32Array = PackedInt32Array()
var _req_def: PackedInt32Array = PackedInt32Array()
var _req_with: PackedInt32Array = PackedInt32Array()
var _req_n: PackedInt32Array = PackedInt32Array()
var _busy: PackedInt32Array = PackedInt32Array()
var _avoid: PackedVector3Array = PackedVector3Array()
var _sieging: bool = false          ## the slot being thought runs a siege (`_collect`)
var _ids: PackedInt32Array = PackedInt32Array()
var _spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.GUARD)
var _index: Dictionary = {}


## `lock_s`: the human-order lock (BookParams.lock_s); `index`: the content entity_index (a book raid's names).
func _init(params: MilitaryParams, sites: MapSites, lock_s: float, tick_hz: int, index: Dictionary) -> void:
	prm = params
	_sites = sites
	_lock_ticks = roundi(lock_s * float(tick_hz))
	_index = index
	runner = SquadRunner.new(params)
	raids = RaidPlanner.new(params, sites)
	sieges = SiegePlanner.new(params, sites)
	pool = ForcePool.new(params)
	st_raids = _per_slot(); st_sieges = _per_slot(); st_raid_strikes = _per_slot(); st_siege_strikes = _per_slot()
	st_aborts = _per_slot(); st_aborts_strike = _per_slot(); st_musters = _per_slot(); st_guards = _per_slot()
	_next_raid = _per_slot(); _next_siege = _per_slot(); _next_muster = _per_slot(); _next_defence = _per_slot()
	_req_def = _per_slot(); _req_with = _per_slot(); _req_n = _per_slot()
	_reset()


## A book `raid` step (05 s7.3): `target` a raid def or `<def>_line` (e.g. `harvester_line`), `with` `<class>:<n>`;
## the next think of `slot` plans that raid at once (unknown names: any target, the default squad).
func request_raid(slot: int, target: StringName, with: StringName) -> void:
	var t: String = String(target).trim_suffix("_line")
	var w: PackedStringArray = String(with).split(":")
	_req_def[slot] = BookParams.def_of(_index, StringName(t))
	_req_with[slot] = BookParams.def_of(_index, StringName(w[0])) if w.size() > 0 else -1
	_req_n[slot] = int(w[1]) if w.size() > 1 and w[1].is_valid_int() else 0


## The live squads of `slot` (tests, the bot inspector).
func squads_of(slot: int) -> Array[Squad]:
	var out: Array[Squad] = []
	for q: Squad in _squads:
		if q.slot == slot:
			out.append(q)
	return out


## AI-34: whether `id` is a member of one of `slot`'s squads (no allocation).
func in_squad(slot: int, id: int) -> bool:
	for q: Squad in _squads:
		if q.slot == slot and q.has(id):
			return true
	return false


## One think of bot `slot` on team `team` at `tier`; `handed_over`: the opening book is done (05 s7.3).
func think(slot: int, team: int, tier: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost,
		handed_over: bool) -> void:
	_collect(slot)
	pool.load(perc, v, slot, tick, _busy, _lock_ticks)
	var live: int = _step_squads(slot, tick, v, perc, tmap, host)
	if not handed_over and _req_def[slot] == NO_REQUEST:
		return
	var home: Vector3 = _home(slot, perc)
	if handed_over and tick >= _next_defence[slot]:
		_next_defence[slot] = tick + prm.defence_ticks
		var _g: int = _defend(slot, v, perc, tmap, host)
	if live < prm.squads_of(tier) and host.cmds_left > 0 and (tick >= _next_raid[slot] or _req_def[slot] != NO_REQUEST):
		_next_raid[slot] = tick + prm.raid_every(tier)
		_launch(slot, team, tier, tick, v, perc, tmap, home, handed_over)
	if handed_over and tick >= _next_muster[slot]:
		_next_muster[slot] = tick + prm.muster_ticks
		_muster(slot, team, v, host)


## AI-29 (05 s9 caretaker): the defence response only, every `defence_period_s`: no squads, raids, sieges or muster.
## Orders only fighters with no order head or a GUARD this slot gave at or after tick `since` (the owner's standing
## orders stay). The GUARDed entity when a command went out, else 0.
func defend_only(slot: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, since: int) -> int:
	if tick < _next_defence[slot]:
		return 0
	_next_defence[slot] = tick + prm.defence_ticks
	_collect(slot)
	pool.load(perc, v, slot, tick, _busy, _lock_ticks)
	return _defend(slot, v, perc, tmap, host, since)


# One launch turn (the raid cadence): a due siege (MatchArc EXPAND on, `siege_period_s` since the last one, none
# running) is tried first and, while it waits for free units, holds the raids for up to `siege_hold_s` (then it waits a
# period); then a raid. A book's raid request is retried every think until the hand-over, then once.
func _launch(slot: int, team: int, tier: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, home: Vector3,
		handed_over: bool) -> void:
	var arc: int = v.match_arc()
	if handed_over and arc >= MatchArc.Arc.EXPAND and tick >= _next_siege[slot] and not _sieging:
		if _plan_siege(slot, team, tick, v, perc, tmap, home, arc) == 1:
			_next_siege[slot] = tick + prm.siege_every(tier)
			return
		if tick < _next_siege[slot] + prm.siege_hold_ticks:
			return
		_next_siege[slot] = tick + prm.siege_every(tier)
	if _plan_raid(slot, team, tick, v, perc, tmap, home) == 0 and handed_over:
		_drop_request(slot)


func _plan_siege(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, home: Vector3, arc: int) -> int:
	var exposure: bool = v.match_phase() == MatchRules.Phase.EXPOSURE
	var q: Squad = Squad.new()
	if not sieges.plan(q, slot, team, tick, v, perc, tmap, pool, home, raids, arc >= MatchArc.Arc.SIEGE or exposure, exposure):
		return 0
	_squads.append(q)
	st_sieges[slot] += 1
	return 1


func _plan_raid(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, home: Vector3) -> int:
	var q: Squad = Squad.new()
	var req: bool = _req_def[slot] != NO_REQUEST
	if not raids.plan(q, slot, team, tick, v, perc, tmap, pool, home, _avoid, _req_def[slot] if req else -1,
			_req_with[slot] if req else -1, _req_n[slot] if req else 0):
		return 0
	_drop_request(slot)
	_squads.append(q)
	st_raids[slot] += 1
	return 1


func _drop_request(slot: int) -> void:
	_req_def[slot] = NO_REQUEST
	_req_with[slot] = -1
	_req_n[slot] = 0


# The ids in `slot`'s squads (`_busy`) and their target points (`_avoid`).
func _collect(slot: int) -> void:
	var _a: int = _busy.resize(0)
	var _b: int = _avoid.resize(0)
	_sieging = false
	_busy.append_array(reserved)
	for q: Squad in _squads:
		if q.slot == slot:
			_sieging = _sieging or q.kind == Squad.Kind.SIEGE
			_busy.append_array(q.members)
			var _c: bool = _avoid.push_back(q.target_pos)


# Steps the slot's squads; drops the DONE ones; returns how many live on.
func _step_squads(slot: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost) -> int:
	var live: int = 0
	var i: int = 0
	while i < _squads.size():
		var q: Squad = _squads[i]
		if q.slot != slot:
			i += 1
			continue
		var was_struck: bool = q.struck
		var aborts: int = runner.stats_aborts
		var in_strike: int = runner.stats_aborts_strike
		var alive: bool = runner.step(q, tick, v, perc, tmap, host, _lock_ticks)
		st_aborts[slot] += runner.stats_aborts - aborts
		st_aborts_strike[slot] += runner.stats_aborts_strike - in_strike
		if q.struck and not was_struck:
			if q.kind == Squad.Kind.RAID:
				st_raid_strikes[slot] += 1
			else:
				st_siege_strikes[slot] += 1
		if alive:
			live += 1
			i += 1
		else:
			_squads.remove_at(i)
	return live


# The slot's start position (public map), else its first own asset.
func _home(slot: int, perc: Perception) -> Vector3:
	var d: Vector3 = _sites.slot_dir(slot)
	if d != Vector3.ZERO:
		return d * Sphere.PLANET_RADIUS
	return perc.own_pos[0] if perc.n_own > 0 else Vector3.ZERO


# 05 s7.6 defence response: the hottest own structure (its cell's pressure / own defence above `defence_ratio`; ties:
# the more valuable) is GUARDed by the free gun ships within `defence_radius_m` of it (one command; ships already
# guarding it are left alone). A cell under pressure without a structure (a Harvester line) draws no GUARD.
func _defend(slot: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, since: int = -1) -> int:
	if host.cmds_left <= 0:
		return 0
	var gi: int = _hottest_structure(perc, tmap)
	if gi < 0:
		return 0
	var guard: int = perc.own_id[gi]
	var at: Vector3 = perc.own_pos[gi]
	var r2: float = prm.defence_radius_m * prm.defence_radius_m
	var _z: int = _ids.resize(0)
	for k: int in pool.n:
		if (prm.cls[pool.def[k]] & MilitaryParams.CLS_FIGHTER) == 0 or pool.pos[k].distance_squared_to(at) > r2:
			continue
		var h: OrderSpec = v.order_head(pool.id[k])
		if since >= 0 and h != null and not (h.kind == OrderSpec.Kind.GUARD and h.issuer == slot and h.issue_tick >= since):
			continue
		if (h == null or h.kind != OrderSpec.Kind.GUARD or h.target != guard) and _ids.size() < Squad.MAX_MEMBERS:
			var _a: bool = _ids.push_back(pool.id[k])
	if _ids.is_empty():
		return 0
	_spec.kind = OrderSpec.Kind.GUARD
	_spec.target = guard
	_spec.point = Vector3.ZERO
	_spec.flags = 0
	if host.submit(Command.order(slot, _ids, _spec)).code != CommandResult.Code.ACCEPTED:
		return 0
	st_guards[slot] += 1
	return guard


# The own-asset index of the structure whose cell has the highest pressure / own defence above `defence_ratio` (ties:
# the more valuable, a Core counting `core_value` more); -1 when none.
func _hottest_structure(perc: Perception, tmap: ThreatMap) -> int:
	var best: int = -1
	var best_r: float = prm.defence_ratio
	var best_v: float = -1.0
	for i: int in perc.n_own:
		var d: int = perc.own_def[i]
		if d < DefRanges.STRUCTURE_BASE:
			continue
		var c: int = perc.own_cell[i]
		var r: float = tmap.pressure(c) / maxf(tmap.ch[ThreatMap.OWN_DEFENCE * ThreatMap.CELLS + c], tmap.tables.defence_floor)
		var val: float = prm.value[d] + (prm.core_value if d == prm.core_def else 0.0)
		if r > best_r or (best >= 0 and r == best_r and val > best_v):
			best = i
			best_r = r
			best_v = val
	return best


# Stand-in for AI-26: queue one unit of the `muster` class with the largest deficit fraction whose factory stands, has
# fewer than `muster_queue_max` items queued, and leaves `muster_reserve_ore` after its cost; a class the host cannot
# order yet (its prerequisite missing, e.g. the Bomber's Hangar) passes to the next one (the sim stays the judge).
func _muster(slot: int, team: int, v: SimView, host: CommanderHost) -> void:
	var funds: float = v.stockpile(team).x - v.team_owed(team).x
	var tried: int = 0
	for _pass: int in prm.muster_defs.size():
		var best: int = -1
		var best_f: float = 0.0
		for k: int in prm.muster_defs.size():
			var d: int = prm.muster_defs[k]
			var f: float = _deficit(d, funds, v) if (tried & (1 << k)) == 0 else 0.0
			if f > best_f:
				best_f = f
				best = k
		if best < 0:
			return
		tried |= 1 << best
		if host.produce(prm.muster_defs[best], 1) == OpeningBook.Out.DONE:
			st_musters[slot] += 1
			return


# The muster deficit fraction of `d` (0.0: none, or its factory is missing, full or the funds too low).
func _deficit(d: int, funds: float, v: SimView) -> float:
	var want: int = prm.muster_n[d]
	var fac: int = pool.first[prm.factory[d]] if prm.factory[d] >= 0 else 0
	if want <= 0 or pool.have[d] >= want or fac == 0 or funds - prm.value[d] < prm.muster_reserve_ore:
		return 0.0
	if v.production_queue(fac).size() >= prm.muster_queue_max:
		return 0.0
	return float(want - pool.have[d]) / float(want)


func serialize() -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	for arr: PackedInt32Array in [_next_raid, _next_siege, _next_muster, _next_defence, _req_def, _req_with, _req_n]:
		for x: int in arr:
			b.put_32(x)
	b.put_u16(_squads.size())
	for q: Squad in _squads:
		q.write(b)
	return b.data_array


## False (and nothing kept) on malformed bytes; empty bytes reset to the start state.
func deserialize(bytes: PackedByteArray) -> bool:
	_reset()
	if bytes.is_empty():
		return true
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	if b.get_available_bytes() < 1 + 7 * 4 * PlayerTable.SLOTS + 2 or b.get_u8() != FORMAT:
		return false
	_next_raid = _slots(b)
	_next_siege = _slots(b)
	_next_muster = _slots(b)
	_next_defence = _slots(b)
	_req_def = _slots(b)
	_req_with = _slots(b)
	_req_n = _slots(b)
	var n: int = b.get_u16()
	for _i: int in n:
		var q: Squad = Squad.read(b)
		if q == null:
			_reset()
			return false
		_squads.append(q)
	return true


# A zeroed array of one int per player slot.
static func _per_slot() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var _r: int = out.resize(PlayerTable.SLOTS)
	out.fill(0)
	return out


static func _slots(b: StreamPeerBuffer) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for _k: int in PlayerTable.SLOTS:
		var _a: bool = out.push_back(b.get_32())
	return out


func _reset() -> void:
	_squads.clear()
	_next_raid.fill(0)
	_next_siege.fill(0)
	_next_muster.fill(0)
	_next_defence.fill(0)
	_req_n.fill(0)
	_req_def.fill(NO_REQUEST)
	_req_with.fill(-1)
