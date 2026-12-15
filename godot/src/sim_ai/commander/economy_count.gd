class_name EconomyCount extends RefCounted
## One think's facts for the reactive economy (05 s7.5, AI-25), filled by `load` in one pass over the team's own list
## (the slot's entities only) plus the planner's loaded structure lists: counts by def (sites included / finished), ships
## and docked ships, finished structures, own sites and their projected power, the Ice income of the team's Extractors,
## the Ore Fields a finished Refinery serves and the slot's Core. Preallocated; `load` allocates nothing.

var have: PackedInt32Array = PackedInt32Array()   ## [def] the slot's entities, sites included
var done: PackedInt32Array = PackedInt32Array()   ## [def] finished ones
var ships: int = 0
var docked: int = 0
var structs_done: int = 0
var sites: int = 0                                ## own structures still assembling
var site_supply: float = 0.0                      ## power the own sites add when finished (a Solar Array at its sun)
var site_demand: float = 0.0
var solar_power: float = 0.0                      ## one Solar Array's power in full sun
var ice_income: float = 0.0                       ## Ice / s of the Cold Traps the team's finished Extractors sit on
var served_fields: int = 0                        ## Ore Fields with a finished team Refinery within field_served_m
var core: Vector3 = Vector3.ZERO                  ## the slot's Core (unit direction; ZERO without one)
var first: PackedInt32Array = PackedInt32Array()  ## AI-26: [def] the first finished own structure of the def (0: none)

var harvester: int = -1
var solar: int = -1
var reactor: int = -1
var extractor: int = -1
var pylon: int = -1
var refinery: int = -1
var pad: int = -1
var hangar: int = -1
var outpost: int = -1
var core_def: int = -1

var _power: PackedFloat32Array = PackedFloat32Array()
var _is_solar: PackedByteArray = PackedByteArray()
var _value: PackedFloat32Array = PackedFloat32Array()
var _planner: BuildPlanner = null
var _sites: MapSites = null
var _served_m: float = 0.0
var _served_c2: float = 0.0
var _hold_c2: float = 0.0
var _trap_c2: PackedFloat32Array = PackedFloat32Array()   ## per trap: squared chord of its radius + one build cell
var _mark: PackedByteArray = PackedByteArray()            ## scratch: a trap / field counted once


func _init(content: ContentSet) -> void:
	var ix: Dictionary = content.entity_index
	harvester = BookParams.def_of(ix, &"harvester")
	solar = BookParams.def_of(ix, &"solar_array")
	reactor = BookParams.def_of(ix, &"reactor")
	extractor = BookParams.def_of(ix, &"ice_extractor")
	pylon = BookParams.def_of(ix, &"relay_pylon")
	refinery = BookParams.def_of(ix, &"refinery")
	pad = BookParams.def_of(ix, &"pad")
	hangar = BookParams.def_of(ix, &"hangar")
	outpost = BookParams.def_of(ix, &"outpost")
	core_def = BookParams.def_of(ix, &"core")
	var n: int = DefRanges.END
	var _r: Array[int] = [first.resize(n), have.resize(n), done.resize(n), _power.resize(n), _is_solar.resize(n), _value.resize(n)]
	_power.fill(0.0)
	_is_solar.fill(0)
	_value.fill(0.0)
	for sd: StructureDef in content.structures:
		_power[sd.def_id] = sd.power
		_is_solar[sd.def_id] = 1 if sd.solar else 0
		_value[sd.def_id] = float(sd.cost_ore)
	solar_power = _power[solar] if solar >= 0 else 0.0


## `served_m` = EconomyParams.field_served_m (set once by the manager).
func set_served_m(m: float) -> void:
	_served_m = m
	_served_c2 = _chord2(m)


## AI-26: the radius (m) within which a finished own Refinery or Outpost holds an Ore Field (EconomyParams.pole_hold_m).
func set_hold_m(m: float) -> void:
	_hold_c2 = _chord2(m)


## Fills the think's facts for `slot` (`sun`: the sun's direction now, `band_deg`: economy.json solar_band_deg).
func load(slot: int, v: SimView, perc: Perception, planner: BuildPlanner, map: MapSites, sun: Vector3, band_deg: float) -> void:
	_planner = planner
	if _sites != map:
		_sites = map
		var _r: int = _trap_c2.resize(map.trap_count())
		for t: int in map.trap_count():
			_trap_c2[t] = _chord2(map.trap_radius(t) + BookParams.cell_m())
	have.fill(0)
	done.fill(0)
	first.fill(0)
	ships = 0
	docked = 0
	structs_done = 0
	sites = 0
	site_supply = 0.0
	site_demand = 0.0
	core = Vector3.ZERO
	for i: int in perc.n_own:
		var id: int = perc.own_id[i]
		if v.owner(id) != slot:
			continue
		var d: int = perc.own_def[i]
		var fl: int = v.flags(id) if DefRanges.kind_of(d) != DefRanges.K_GROUND else 0
		_one(d, fl, perc.own_pos[i], sun, band_deg)
		if first[d] == 0 and DefRanges.kind_of(d) == DefRanges.K_STRUCTURE and (fl & EntityStore.F_BUILDING) == 0:
			first[d] = id
	ice_income = _ice_income()
	served_fields = _served()


func _one(d: int, f: int, p: Vector3, sun: Vector3, band_deg: float) -> void:
	have[d] += 1
	var kind: int = DefRanges.kind_of(d)
	if kind == DefRanges.K_STRUCTURE and (f & EntityStore.F_BUILDING) != 0:
		sites += 1
		var pw: float = _power[d]
		if _is_solar[d] != 0:
			pw *= Economy.solar_factor(p.normalized(), sun, false, band_deg, 1.0)
		site_supply += maxf(pw, 0.0)
		site_demand += maxf(-pw, 0.0)
		return
	done[d] += 1
	if kind == DefRanges.K_STRUCTURE:
		structs_done += 1
		if d == core_def and core == Vector3.ZERO:
			core = p.normalized()
	elif kind == DefRanges.K_SHIP:
		ships += 1
		docked += 1 if (f & EntityStore.F_DOCKED) != 0 else 0


## Own sites of `def` still assembling.
func site_of(def: int) -> int:
	return have[def] - done[def]


# The Ice / s of the traps under the team's finished Extractors (planner lists; a trap counts once): Extractors x traps.
func _ice_income() -> float:
	var sum: float = 0.0
	var _r: int = _mark.resize(maxi(_sites.trap_count(), _sites.field_count()))
	_mark.fill(0)
	for i: int in _planner.own_n:
		if _planner.own_def[i] != extractor or _planner.own_done[i] == 0:
			continue
		for t: int in _sites.trap_count():
			if _mark[t] == 0 and _planner.own_dir[i].distance_squared_to(_sites.trap_dir(t)) <= _trap_c2[t]:
				_mark[t] = 1
				sum += _sites.trap_rate(t)
	return sum


# Whether an Extractor (own finished / own any / known enemy) stands on trap `t`.
func _extractor_on(t: int, own_done_only: bool, foes: bool) -> bool:
	var at: Vector3 = _sites.trap_dir(t)
	var r2: float = _trap_c2[t]
	for i: int in _planner.own_n:
		if _planner.own_def[i] == extractor and (_planner.own_done[i] != 0 or not own_done_only) and _planner.own_dir[i].distance_squared_to(at) <= r2:
			return true
	if foes:
		for i: int in _planner.foe_n:
			if _planner.foe_def[i] == extractor and _planner.foe_dir[i].distance_squared_to(at) <= r2:
				return true
	return false


# Ore Fields with a finished team Refinery within field_served_m: Refineries x fields.
func _served() -> int:
	var n: int = 0
	_mark.fill(0)
	for i: int in _planner.own_n:
		if _planner.own_def[i] != refinery or _planner.own_done[i] == 0:
			continue
		for f: int in _sites.field_count():
			if _mark[f] == 0 and _planner.own_dir[i].distance_squared_to(_sites.field_dir(f)) <= _served_c2:
				_mark[f] = 1
				n += 1
	return n


## The free Cold Trap (no Extractor, own or known enemy, on it) nearest to the slot's Core within `reach_m`; -1 none.
func free_trap(_slot: int, reach_m: float) -> int:
	if core == Vector3.ZERO:
		return -1
	var best: int = -1
	var best_d: float = _chord2(reach_m)
	for t: int in _sites.trap_count():
		var d: float = _sites.trap_dir(t).distance_squared_to(core)
		if d <= best_d and not _extractor_on(t, false, true):
			best_d = d
			best = t
	return best


## AI-26 (05 s7.5 pole rule): the share of `slot`'s half of the Ore Fields (its home fields and the `contested` one) held by
## the team: a finished own Refinery or Outpost within the hold radius (`set_hold_m`) of the field's centre; 0 when none.
func held01(slot: int, contested: Vector3) -> float:
	var total: int = 0
	var held: int = 0
	for f: int in _sites.field_count():
		if _sites.field_slot(f) == slot or _sites.field_dir(f) == contested:
			total += 1
			held += 1 if _holds(_sites.field_dir(f)) else 0
	return float(held) / float(total) if total > 0 else 0.0


## AI-26 (05 s7.5 pole): a second Outpost toward the map's pole is due once an own Outpost stands, from `pole_after_s` on,
## while the team holds `pole_hold_frac` of its half's Ore Fields (`held01`) and the map has a pole.
func pole_due(slot: int, tick: int, p: EconomyParams) -> bool:
	if tick < p.pole_after_ticks or done[outpost] == 0 or core == Vector3.ZERO or _sites.pole(core) == Vector3.ZERO:
		return false
	return held01(slot, _sites.contested(core)) >= p.pole_hold_frac


func _holds(at: Vector3) -> bool:
	for i: int in _planner.own_n:
		var d: int = _planner.own_def[i]
		if (d == refinery or d == outpost) and _planner.own_done[i] != 0 and _planner.own_dir[i].distance_squared_to(at) <= _hold_c2:
			return true
	return false


## The first home Ore Field of `slot` (file order) with no team Refinery, finished or not, within field_served_m; ZERO.
func unserved_home_field(slot: int) -> Vector3:
	var r2: float = _served_c2
	for f: int in _sites.field_count():
		if _sites.field_slot(f) != slot:
			continue
		var at: Vector3 = _sites.field_dir(f)
		var served: bool = false
		for i: int in _planner.own_n:
			if _planner.own_def[i] == refinery and _planner.own_dir[i].distance_squared_to(at) <= r2:
				served = true
				break
		if not served:
			return at
	return Vector3.ZERO


## Ore left in `slot`'s home Ore Fields / their capacity (the team harvests them: its vision); 1 without home fields.
func home_left01(slot: int, v: SimView) -> float:
	var left: float = 0.0
	var cap: float = 0.0
	for f: int in _sites.field_count():
		if _sites.field_slot(f) == slot:
			left += float(v.field_remaining(f))
			cap += float(_sites.field_capacity(f))
	return left / cap if cap > 0.0 else 1.0


## The asset a tower protects: the most valuable team structure in the own structure cell with the highest pressure /
## defence (`hot_ratio`), else the slot's Core. Scans the own list only (structures' cells), never all 384 cells.
func protected(_slot: int, perc: Perception, tmap: ThreatMap) -> Vector3:
	var best: Vector3 = core
	var best_r: float = 0.0
	var best_v: float = -1.0
	if tmap == null:
		return best
	for i: int in perc.n_own:
		var d: int = perc.own_def[i]
		if DefRanges.kind_of(d) != DefRanges.K_STRUCTURE:
			continue
		var r: float = _ratio(tmap, perc.own_cell[i])
		if r > best_r or (r == best_r and r > 0.0 and _value[d] > best_v):
			best_r = r
			best_v = _value[d]
			best = perc.own_pos[i].normalized()
	return best


## The highest pressure / max(own defence, floor) over the cells of the team's structures; 0 when none is pressed.
func hot_ratio(perc: Perception, tmap: ThreatMap) -> float:
	var best: float = 0.0
	if tmap == null:
		return best
	for i: int in perc.n_own:
		if DefRanges.kind_of(perc.own_def[i]) == DefRanges.K_STRUCTURE:
			best = maxf(best, _ratio(tmap, perc.own_cell[i]))
	return best


static func _ratio(tmap: ThreatMap, c: int) -> float:
	return tmap.pressure(c) / maxf(tmap.ch[ThreatMap.OWN_DEFENCE * ThreatMap.CELLS + c], tmap.tables.defence_floor)


# Squared chord between unit vectors for an arc of `m` metres.
static func _chord2(m: float) -> float:
	var a: float = m / BuildPlanner.R
	return 2.0 - 2.0 * cos(a)
