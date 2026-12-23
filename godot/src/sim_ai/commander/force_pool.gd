class_name ForcePool extends RefCounted
## One bot's combat units this think (05 s7.6, s7.9; AI-27), from one pass over its team's `Perception` own list: the
## FREE ones (own slot, a raid or siege class, not POSSESSED, not under another player's order inside the human-order
## lock, not in a squad, not flying home, fuel and hull above the floors), every combat unit by def (the muster's
## counts) and the first finished own structure of each def (the factories). Preallocated; `load` allocates nothing.

var n: int = 0
var id: PackedInt32Array = PackedInt32Array()
var def: PackedInt32Array = PackedInt32Array()
var pos: PackedVector3Array = PackedVector3Array()
var power: PackedFloat32Array = PackedFloat32Array()     ## strength (DPS) by pool index
var fuel: PackedFloat32Array = PackedFloat32Array()      ## fuel01 by pool index (read by `is_free`)
var taken: PackedByteArray = PackedByteArray()
var have: PackedInt32Array = PackedInt32Array()          ## by def id: own combat units of the slot (free or not)
var first: PackedInt32Array = PackedInt32Array()         ## by def id: the first finished own structure (0: none)
var stats_reads: int = 0                                 ## SimView reads of the last `load` (work counter)

var _prm: MilitaryParams
var _fuel: float = 0.0


func _init(prm: MilitaryParams) -> void:
	_prm = prm
	var _r: Array[int] = [have.resize(DefRanges.END), first.resize(DefRanges.END)]
	_grow(32)


func _grow(cap: int) -> void:
	var _r: Array[int] = [id.resize(cap), def.resize(cap), power.resize(cap), taken.resize(cap), fuel.resize(cap)]
	var _p: int = pos.resize(cap)


## Rebuilds the pool of `slot` at `tick`; `busy` = ids already in a squad; `lock_ticks` = the human-order lock.
func load(perc: Perception, v: SimView, slot: int, tick: int, busy: PackedInt32Array, lock_ticks: int) -> void:
	n = 0
	stats_reads = 0
	have.fill(0)
	first.fill(0)
	for i: int in perc.n_own:
		var d: int = perc.own_def[i]
		var oid: int = perc.own_id[i]
		if d >= DefRanges.STRUCTURE_BASE:
			if first[d] == 0 and (v.flags(oid) & EntityStore.F_BUILDING) == 0:
				first[d] = oid
				stats_reads += 1
			continue
		if (_prm.cls[d] & (MilitaryParams.CLS_RAID | MilitaryParams.CLS_SIEGE)) == 0 or v.owner(oid) != slot:
			continue
		have[d] += 1
		stats_reads += 1
		if busy.has(oid) or not is_free(oid, v, slot, tick, lock_ticks):
			continue
		if n == id.size():
			_grow(n * 2)
		id[n] = oid
		def[n] = d
		pos[n] = perc.own_pos[i]
		power[n] = _prm.strength[d]
		fuel[n] = _fuel
		taken[n] = 0
		n += 1


## `oid` may take a bot order now: not POSSESSED, no other player's order inside the lock, not flying home, fuel and
## hull at or above the floors (05 s7.9: the bot never orders a possessed unit nor overrides a human inside the lock).
func is_free(oid: int, v: SimView, slot: int, tick: int, lock_ticks: int) -> bool:
	stats_reads += 4
	_fuel = v.fuel01(oid)
	if v.possessor(oid) != -1 or _fuel < _prm.min_fuel01 or v.hp01(oid) < _prm.min_hp01:
		return false
	var h: OrderSpec = v.order_head(oid)
	if h == null:
		return true
	if h.kind == OrderSpec.Kind.RETURN:
		return false
	return h.issuer == -1 or h.issuer == slot or tick - h.issue_tick >= lock_ticks


## Total strength of the free units of class bits `mask` (and of def `only` when >= 0).
func strength(mask: int, only: int) -> float:
	var s: float = 0.0
	for k: int in n:
		if taken[k] == 0 and (_prm.cls[def[k]] & mask) != 0 and (only < 0 or def[k] == only):
			s += power[k]
	return s


## The longest one-way reach (m) among the free units of class bits `mask`: on their fuel now, or (`full`) on a full
## tank (a siege refuels in FORM); 0.0 when none.
func reach_max(mask: int, full: bool) -> float:
	var r: float = 0.0
	for k: int in n:
		if taken[k] == 0 and (_prm.cls[def[k]] & mask) != 0:
			r = maxf(r, _prm.reach[def[k]] * (1.0 if full else fuel[k]))
	return r


## Nearest-first selection toward `at` of free units of class bits `mask` (and def `only` when >= 0) whose one-way
## reach covers `dist_m` until their strength reaches `need` and at least `min_n` are in, at most `max_n`. Raids
## (`siege` false): reach on the fuel they have (MilitaryParams.reach x fuel01). Sieges: every match up to the cap, reach
## on a full tank. Marks them taken and writes their ids to `out` (resized). Returns the count, 0 (nothing taken) when
## the need or the minimum cannot be met.
func pick(at: Vector3, dist_m: float, mask: int, only: int, need: float, min_n: int, max_n: int, siege: bool, out: PackedInt32Array) -> int:
	var _r: int = out.resize(0)
	var got: float = 0.0
	while out.size() < max_n and (siege or got < need or out.size() < min_n):
		var best: int = -1
		var best_d: float = INF
		for k: int in n:
			if taken[k] != 0 or (_prm.cls[def[k]] & mask) == 0 or (only >= 0 and def[k] != only):
				continue
			if _prm.reach[def[k]] * (1.0 if siege else fuel[k]) < dist_m:
				continue
			var dd: float = pos[k].distance_squared_to(at)
			if dd < best_d:
				best_d = dd
				best = k
		if best < 0:
			break
		taken[best] = 1
		got += power[best]
		var _a: bool = out.push_back(id[best])
	if got >= need and out.size() >= min_n:
		return out.size()
	for oid: int in out:
		taken[id.find(oid)] = 0
	var _z: int = out.resize(0)
	return 0


## Def of the pool member `oid` (-1 when not in the pool).
func def_of(oid: int) -> int:
	var k: int = id.find(oid)
	return def[k] if k >= 0 and k < n else -1


## AI-29 (moved from `CommanderHost`, D7; `idle_only`: no order head at all): the own unit of `classes` nearest to `site` that is free: not POSSESSED, not under a human's order inside the lock. An
## undocked unit is preferred (a docked one waits for SERVICED, 05 s6 DOCKED row); a docked one only when none else exists.
static func nearest(perc: Perception, v: SimView, classes: PackedInt32Array, site: Vector3, slot: int, tick: int,
		lock_ticks: float, min_fuel01: float, idle_only: bool) -> int:
	var best: int = 0
	var best_d: float = INF
	var dock: int = 0
	var dock_d: float = INF
	for i: int in perc.n_own:
		var oid: int = perc.own_id[i]
		if not classes.has(perc.own_def[i]) or v.owner(oid) != slot or v.possessor(oid) != -1:
			continue
		var h: OrderSpec = v.order_head(oid)
		if h != null and idle_only:
			continue
		if h != null and h.issuer != -1 and h.issuer != slot and float(tick - h.issue_tick) < lock_ticks:
			continue
		var d: float = perc.own_pos[i].distance_squared_to(site)
		if (v.flags(oid) & EntityStore.F_DOCKED) == 0 and v.fuel01(oid) < min_fuel01:
			continue
		if (v.flags(oid) & EntityStore.F_DOCKED) != 0:
			if d < dock_d:
				dock_d = d
				dock = oid
		elif d < best_d:
			best_d = d
			best = oid
	return best if best != 0 else dock
