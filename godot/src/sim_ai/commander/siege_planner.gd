class_name SiegePlanner extends RefCounted
## 05 s7.6 siege planner (AI-27), every `siege_period_s` from MatchArc EXPAND on. Cells = the interest cells holding a
## usable enemy structure contact, plus (public map + lobby) each enemy player's start slot while the team knows no
## structure there (value `core_value` x `public_value_mult`). Score = enemy value / (1 + defence) x staleness, a Core's
## cell x `core_pref_mult` from MatchArc SIEGE on or at Core Exposure; defence = the cell's AIR_LOW + GROUND threat
## (`unknown_defence_dps` for a cell the team never saw). Up to `candidates` cells are tried in score order; the first
## whose `siege_mult` (at exposure `exposure_mult`) x defence the free siege-class strength reaches with at least
## `siege_min` units launches: every free siege-class unit up to `siege_max`, nearest first. Target: the cell's known Core, else its most valuable known structure. Cells beyond
## the free siege units' longest full-tank reach (`ForcePool.reach_max`; the squad refuels in FORM) are not scored.

var stats_cells: int = 0            ## cells scored by the last plan (work counter)

var _prm: MilitaryParams
var _sites: MapSites
var _val: PackedFloat32Array = PackedFloat32Array()      ## [cell] value of the known structures (scratch, reset after use)
var _tgt: PackedInt32Array = PackedInt32Array()          ## [cell] best known target there
var _tgt_v: PackedFloat32Array = PackedFloat32Array()    ## [cell] its value (a Core: core_value + its cost)
var _core: PackedByteArray = PackedByteArray()           ## [cell] holds a known Core
var _cells: PackedInt32Array = PackedInt32Array()        ## touched cells, first `_nc`
var _nc: int = 0
var _pick: PackedInt32Array = PackedInt32Array()
var _c_sc: PackedFloat32Array = PackedFloat32Array()     ## candidates (cells + public Core guesses): score
var _c_def: PackedFloat32Array = PackedFloat32Array()    ## its defence
var _c_at: PackedVector3Array = PackedVector3Array()     ## its target point
var _c_tgt: PackedInt32Array = PackedInt32Array()        ## its target id (0: a public guess)
var _cn: int = 0


func _init(prm: MilitaryParams, sites: MapSites) -> void:
	_prm = prm
	_sites = sites
	var n: int = ThreatMap.CELLS
	var _r: Array[int] = [_val.resize(n), _tgt.resize(n), _tgt_v.resize(n), _core.resize(n), _cells.resize(n)]
	var m: int = n + sites.slot_count()
	var _s: Array[int] = [_c_sc.resize(m), _c_def.resize(m), _c_at.resize(m), _c_tgt.resize(m)]
	_val.fill(0.0)
	_tgt.fill(0)
	_tgt_v.fill(0.0)
	_core.fill(0)


## Plans one siege for `slot` into `q` through `raids` (shared plan fields); false when nothing can be besieged now.
## `core_first`: MatchArc SIEGE or later, or Core Exposure; `exposure`: the Core Exposure multiplier applies.
func plan(q: Squad, slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, pool: ForcePool,
		home: Vector3, raids: RaidPlanner, core_first: bool, exposure: bool) -> bool:
	_nc = 0
	stats_cells = 0
	_known(perc, tick)
	_score(slot, team, v, perc, tmap, home, pool.reach_max(MilitaryParams.CLS_SIEGE, true), core_first)
	_reset()
	var mult: float = _prm.exposure_mult if exposure else _prm.siege_mult
	var strength: float = pool.strength(MilitaryParams.CLS_SIEGE, -1)
	for _t: int in _prm.candidates:
		var k: int = _take_best()
		if k < 0:
			return false
		var need: float = mult * _c_def[k]
		if need > strength:
			continue
		var at: Vector3 = _c_at[k]
		if pool.pick(at, RaidPlanner.arc_m(home, at), MilitaryParams.CLS_SIEGE, -1, need, _prm.siege_min, _prm.siege_max, true, _pick) > 0:
			raids.fill_siege(q, slot, tick, _c_tgt[k], at, home, v, perc, tmap, _pick, _c_def[k])
			return true
	return false


# Scores every binned cell and every public Core guess within `reach` into the candidate arrays (`_cn` of them).
func _score(slot: int, team: int, v: SimView, perc: Perception, tmap: ThreatMap, home: Vector3, reach: float, core_first: bool) -> void:
	_cn = 0
	var pref: float = _prm.core_pref_mult if core_first else 1.0
	for k: int in _nc + _sites.slot_count():
		var c: int = -1
		var at: Vector3 = Vector3.ZERO
		var val: float = 0.0
		if k < _nc:
			c = _cells[k]
			val = _val[c] + (_prm.core_value * pref if _core[c] != 0 else 0.0)
			at = _target_pos(perc, _tgt[c])
		else:
			at = _public(v, slot, team, k - _nc, tmap)
			if at == Vector3.ZERO:
				continue
			c = tmap.tables.cell_of(at, -1)
			val = _prm.core_value * _prm.public_value_mult * pref
		if RaidPlanner.arc_m(home, at) > reach:
			continue
		stats_cells += 1
		_c_def[_cn] = _defence(tmap, c)
		_c_sc[_cn] = val / (1.0 + _c_def[_cn])
		_c_at[_cn] = at
		_c_tgt[_cn] = _tgt[c] if k < _nc else 0
		_cn += 1


# The unscored candidate with the best score (marked used), -1 when none is left.
func _take_best() -> int:
	var best: int = -1
	var best_s: float = -1.0
	for k: int in _cn:
		if _c_sc[k] > best_s:
			best_s = _c_sc[k]
			best = k
	if best >= 0:
		_c_sc[best] = -2.0
	return best


## The cell's defence against a siege: its AIR_LOW + GROUND threat; `unknown_defence_dps` when never seen.
func _defence(tmap: ThreatMap, c: int) -> float:
	if tmap.last_seen[c] < 0:
		return _prm.unknown_defence
	return tmap.threat_at(c, ThreatMap.AIR_LOW) + tmap.threat_at(c, ThreatMap.GROUND)


# Usable structure contacts binned per interest cell: value sum, the best target (a Core first, then value).
func _known(perc: Perception, tick: int) -> void:
	for i: int in perc.n_known:
		var s: int = perc.known[i]
		var d: int = perc.k_def[s]
		if d < DefRanges.STRUCTURE_BASE or not perc.usable(s, tick):
			continue
		var c: int = perc.k_cell[s]
		var stale: float = _prm.stale_mult if tick - perc.k_seen[s] > _prm.stale_ticks else 1.0
		if _val[c] == 0.0 and _tgt[c] == 0:
			_cells[_nc] = c
			_nc += 1
		_val[c] += _prm.value[d] * stale
		var tv: float = _prm.value[d] + (_prm.core_value if d == _prm.core_def else 0.0)
		if d == _prm.core_def:
			_core[c] = 1
		if tv > _tgt_v[c] or _tgt[c] == 0:
			_tgt_v[c] = tv
			_tgt[c] = perc.k_id[s]


func _target_pos(perc: Perception, id: int) -> Vector3:
	return perc.k_pos[id & EntityId.SLOT_MASK]


# The start slot `s` of an other-team player as a public Core guess (ground point), ZERO for an own / open slot or a
# cell the team already knows a structure in.
func _public(v: SimView, slot: int, team: int, s: int, tmap: ThreatMap) -> Vector3:
	if s == slot or not _sites.has_slot(s):
		return Vector3.ZERO
	var ps: PlayerStateView = v.player_state(s)
	if ps.kind == PlayerTable.KIND_OPEN or ps.team == team or ps.eliminated:
		return Vector3.ZERO
	var d: Vector3 = _sites.slot_dir(s)
	var c: int = tmap.tables.cell_of(d, -1)
	if _tgt[c] != 0:
		return Vector3.ZERO
	return d * (Sphere.PLANET_RADIUS + v.terrain_height(d))


func _reset() -> void:
	for k: int in _nc:
		var c: int = _cells[k]
		_val[c] = 0.0
		_tgt[c] = 0
		_tgt_v[c] = 0.0
		_core[c] = 0
	_nc = 0
