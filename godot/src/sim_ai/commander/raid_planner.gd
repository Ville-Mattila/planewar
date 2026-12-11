class_name RaidPlanner extends RefCounted
## 05 s7.6 raid planner (AI-27). Candidates: the team's usable contacts of a `raid_targets` def (Harvesters, Haulers,
## Extractors, Pylons, Sensor Masts, Pads) and, from public knowledge only (map and lobby), the home Ore Fields of every
## enemy player not looked at recently. A cheap pass keeps the best `candidates` by value x staleness; each of those is
## scored `value / (1 + route_risk / strength) x staleness` (deck band, from home); the best one whose squad can be
## formed wins. Squad = the nearest free raid-class units whose strength reaches `raid_mult` x the target cell's deck
## threat, at least `raid_min`, at most `raid_max` (a book raid: its class and count). Allocates nothing per plan.

var stats_candidates: int = 0       ## candidates scored by the last plan (work counter)
var stats_risks: int = 0            ## route_risk calls of the last plan

var _prm: MilitaryParams
var _sites: MapSites
var _c_pos: PackedVector3Array = PackedVector3Array()
var _c_val: PackedFloat32Array = PackedFloat32Array()
var _c_id: PackedInt32Array = PackedInt32Array()
var _c_sc: PackedFloat32Array = PackedFloat32Array()     ## the kept candidates' 05 scores (`_score`)
var _c_n: int = 0
var _pick: PackedInt32Array = PackedInt32Array()
var _public_value: float = 0.0


func _init(prm: MilitaryParams, sites: MapSites) -> void:
	_prm = prm
	_sites = sites
	var _r: Array[int] = [_c_pos.resize(prm.candidates), _c_val.resize(prm.candidates), _c_id.resize(prm.candidates),
			_c_sc.resize(prm.candidates)]
	for d: int in DefRanges.END:
		_public_value = maxf(_public_value, prm.value[d] * prm.raid_w[d])
	_public_value *= prm.public_value_mult


## Plans one raid for `slot` into `q` (members picked from `pool`); false when no candidate can be raided now.
## `only` (>= 0): the target def a book raid names; `with_def` / `with_n` (>= 0): its class and count; `avoid` = the
## target points of this bot's live squads.
func plan(q: Squad, slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, pool: ForcePool,
		home: Vector3, avoid: PackedVector3Array, only: int, with_def: int, with_n: int) -> bool:
	_c_n = 0
	stats_candidates = 0
	stats_risks = 0
	_known(perc, tick, only, avoid)
	if only < 0 or _prm.raid_w[only] > 0.0:
		_public(v, slot, team, tick, tmap, avoid)
	var strength: float = maxf(pool.strength(MilitaryParams.CLS_RAID, with_def), 1.0)
	var min_n: int = with_n if with_n > 0 else _prm.raid_min
	var max_n: int = maxi(with_n, _prm.raid_max)
	_score(tmap, home, strength)
	for _t: int in _c_n:
		var best: int = _take_best()
		var at: Vector3 = _c_pos[best]
		var threat: float = tmap.threat_at(tmap.tables.cell_of(at, -1), ThreatMap.AIR_DECK)
		if pool.pick(at, arc_m(home, at), MilitaryParams.CLS_RAID, with_def, _prm.raid_mult * threat, min_n, max_n, false, _pick) > 0:
			_fill(q, Squad.Kind.RAID, slot, tick, _c_id[best], at, home, v, perc, tmap, threat)
			return true
	return false


## A squad's common plan fields; the rally point and the planned risk: rally -> target in its band, at least `basis`
## (the defence the squad was sized against).
func _fill(q: Squad, kind: Squad.Kind, slot: int, tick: int, target: int, at: Vector3, home: Vector3, v: SimView,
		perc: Perception, tmap: ThreatMap, basis: float) -> void:
	q.kind = kind
	q.slot = slot
	q.target = target
	q.target_pos = at
	q.band = ThreatMap.AIR_DECK if kind == Squad.Kind.RAID else ThreatMap.AIR_LOW
	var agl: float = _prm.deck_agl_m if kind == Squad.Kind.RAID else _prm.siege_agl_m
	q.rally = rally_point(at, home, perc, v, _prm, agl)
	q.plan_risk = maxf(tmap.route_risk(q.rally, at, q.band), basis)
	q.members = _pick.duplicate()
	var _z: int = q.member_value.resize(0)
	q.value0 = 0.0
	for id: int in q.members:
		var val: float = _prm.value[v.def_id(id)]
		var _a: bool = q.member_value.push_back(val)
		q.value0 += val
	q.leader = 0
	q.launched = tick
	q.enter(Squad.State.FORM, tick)


## Ground distance (great-circle arc on the datum) between two points.
static func arc_m(a: Vector3, b: Vector3) -> float:
	return a.angle_to(b) * Sphere.PLANET_RADIUS


## The siege planner's entry to the same plan fields (its members were picked into `picked`; `defence` sized them).
func fill_siege(q: Squad, slot: int, tick: int, target: int, at: Vector3, home: Vector3, v: SimView, perc: Perception,
		tmap: ThreatMap, picked: PackedInt32Array, defence: float) -> void:
	_pick = picked
	_fill(q, Squad.Kind.SIEGE, slot, tick, target, at, home, v, perc, tmap, defence)
	_pick = PackedInt32Array()


## 05 s7.6 FORM point: on the arc from `at` toward `home`, `rally_m` short of the target, moved out to `rally_max_m` in
## `rally_step_m` steps while inside a known enemy sensor radius (+ `sensor_margin_m`); `agl` above the ground. Home
## closer than `rally_m`: above home.
static func rally_point(at: Vector3, home: Vector3, perc: Perception, v: SimView, prm: MilitaryParams, agl: float) -> Vector3:
	var a: Vector3 = at.normalized()
	var h: Vector3 = home.normalized()
	var arc: float = a.angle_to(h) * Sphere.PLANET_RADIUS
	var dir: Vector3 = h
	var d: float = prm.rally_m
	while d <= prm.rally_max_m and arc > prm.rally_m:
		dir = Sphere.slerp_dir(a, h, minf(d / arc, 1.0))
		if not _sensed(dir * Sphere.PLANET_RADIUS, perc, prm):
			break
		d += prm.rally_step_m
	return dir * (Sphere.PLANET_RADIUS + v.terrain_height(dir) + agl)


# Inside a known enemy structure's sensor radius (+ margin)?
static func _sensed(p: Vector3, perc: Perception, prm: MilitaryParams) -> bool:
	var sens: PackedFloat32Array = perc.tables.sensor_by_def
	for i: int in perc.n_known:
		var s: int = perc.known[i]
		var d: int = perc.k_def[s]
		if d >= DefRanges.STRUCTURE_BASE and sens[d] > 0.0:
			var r: float = sens[d] + prm.sensor_margin_m
			if perc.k_pos[s].distance_squared_to(p) <= r * r:
				return true
	return false


# Usable contacts of a raid def (or of `only`), not at a live squad's target: insert by value x staleness.
func _known(perc: Perception, tick: int, only: int, avoid: PackedVector3Array) -> void:
	for i: int in perc.n_known:
		var s: int = perc.known[i]
		var d: int = perc.k_def[s]
		if _prm.raid_w[d] <= 0.0 or (only >= 0 and d != only) or not perc.usable(s, tick):
			continue
		var val: float = _prm.value[d] * _prm.raid_w[d] * (_prm.stale_mult if tick - perc.k_seen[s] > _prm.stale_ticks else 1.0)
		if not _avoided(perc.k_pos[s], avoid):
			_insert(perc.k_id[s], perc.k_pos[s], val)


# The home Ore Fields of every other-team player (public map + lobby), unless the team looked at that cell within
# `stale_s` (a usable contact there is already a known candidate).
func _public(v: SimView, slot: int, team: int, tick: int, tmap: ThreatMap, avoid: PackedVector3Array) -> void:
	for s: int in _sites.slot_count():
		if s == slot or not _sites.has_slot(s):
			continue
		var ps: PlayerStateView = v.player_state(s)
		if ps.kind == PlayerTable.KIND_OPEN or ps.team == team or ps.eliminated:
			continue
		for k: int in 2:
			var f: Vector3 = _sites.home_field(s, k + 1)
			if f == Vector3.ZERO:
				continue
			var p: Vector3 = f * (Sphere.PLANET_RADIUS + v.terrain_height(f))
			var seen: int = tmap.last_seen[tmap.tables.cell_of(p, -1)]
			if (seen < 0 or tick - seen > _prm.stale_ticks) and not _avoided(p, avoid):
				_insert(0, p, _public_value)


func _avoided(p: Vector3, avoid: PackedVector3Array) -> bool:
	var r2: float = _prm.strike_radius_m * _prm.strike_radius_m
	for a: Vector3 in avoid:
		if a.distance_squared_to(p) <= r2:
			return true
	return false


# Keeps the best `candidates` by pre-score (insertion; ties: the earlier one).
func _insert(id: int, p: Vector3, val: float) -> void:
	stats_candidates += 1
	var k: int = _c_n
	if k == _c_val.size():
		if val <= _c_val[k - 1]:
			return
		k -= 1
	while k > 0 and _c_val[k - 1] < val:
		if k < _c_val.size():
			_c_val[k] = _c_val[k - 1]
			_c_pos[k] = _c_pos[k - 1]
			_c_id[k] = _c_id[k - 1]
		k -= 1
	_c_val[k] = val
	_c_pos[k] = p
	_c_id[k] = id
	_c_n = mini(_c_n + 1, _c_val.size())


# The 05 score of every kept candidate (route risk from home in the deck band), once per plan.
func _score(tmap: ThreatMap, home: Vector3, strength: float) -> void:
	for k: int in _c_n:
		stats_risks += 1
		_c_sc[k] = _c_val[k] / (1.0 + tmap.route_risk(home, _c_pos[k], ThreatMap.AIR_DECK) / strength)


# The untried candidate with the best score (marked tried; ties: the earlier one).
func _take_best() -> int:
	var best: int = 0
	var best_s: float = -INF
	for k: int in _c_n:
		if _c_sc[k] > best_s:
			best_s = _c_sc[k]
			best = k
	_c_sc[best] = -INF
	return best
