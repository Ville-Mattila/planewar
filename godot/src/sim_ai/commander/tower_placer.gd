class_name TowerPlacer extends RefCounted
## 05 s7.5.1 tower placement for the Commander's Defence rule (AI-25). Per bot slot it keeps a short attack memory (the
## bearing from the Core and the AGL of each enemy ship seen within `attack_radius_m` of an own Core or Outpost, `MEM`
## entries, `attack_memory_s`) and whether an enemy Bomber or Hauler was ever seen. `due` is the trigger (hottest own cell
## pressure / defence above `tower_pressure`, or a structure lost since the last think; `tower_cooldown_s` after a placed
## tower). `tower_type` reads the memory: mostly below `low_agl_m` -> the low tower, mostly above `high_agl_m` -> the high
## one, else a seen Bomber / Hauler -> the missile tower, else the fewer of low / high. `site` scores a fan of `tower_fan`
## directions x `tower_rings` radii (150-350 m) around the protected asset that pass the planner's pre-check:
## S = sum_b w_b max(0, dir . b) / sum_b w_b + value_w x protected value in range / value_per_ore + supply bonus / malus
## - overlap_w x overlap with same-type towers. Reads only the team's Perception and the planner's loaded lists.
## S4: the memory, the seen bits, the cooldown and the structure count of every slot (`write` / `read`).

const MEM: int = 8                  ## attack memory entries per slot
const SEEN_MISSILE: int = 1         ## `seen` bit: an enemy of `missile_seen` was seen
const SEEN_HANGAR: int = 2          ## `seen` bit: an enemy of `hangar_seen` was seen (the Pads rule)

const _AXIS_PICK: float = 0.9          ## |asset.y| above it: the tangent frame starts from +X, not +Y (as BuildPlanner)

var st_placed: PackedInt32Array = PackedInt32Array()   ## towers accepted, by slot (not S4)
var st_scored: int = 0                                 ## candidates scored (work counter)

var _p: EconomyParams
var _planner: BuildPlanner
var _range: PackedFloat32Array = PackedFloat32Array()  ## tower def -> weapon range (m), 0 otherwise
var _value: PackedFloat32Array = PackedFloat32Array()  ## structure def -> Ore cost (protected value)
var _missile: PackedByteArray = PackedByteArray()      ## def -> the `seen` bits its sight sets
var _m_id: PackedInt32Array = PackedInt32Array()       ## [slot * MEM + j]
var _m_tick: PackedInt32Array = PackedInt32Array()
var _m_agl: PackedFloat32Array = PackedFloat32Array()
var _m_bear: PackedVector3Array = PackedVector3Array()  ## tangent unit vector at the Core toward the attacker
var _seen: PackedByteArray = PackedByteArray()
var _next: PackedInt32Array = PackedInt32Array()
var _structs: PackedInt32Array = PackedInt32Array()     ## finished own structures at the last think (-1: none yet)
var _core_def: int = -1
var _outpost_def: int = -1


func _init(params: EconomyParams, content: ContentSet, planner: BuildPlanner) -> void:
	_p = params
	_planner = planner
	_core_def = BookParams.def_of(content.entity_index, &"core")
	_outpost_def = BookParams.def_of(content.entity_index, &"outpost")
	var n: int = DefRanges.END
	var _r: Array[int] = [_range.resize(n), _value.resize(n), _missile.resize(n)]
	_range.fill(0.0)
	_value.fill(0.0)
	_missile.fill(0)
	for sd: StructureDef in content.structures:
		_value[sd.def_id] = float(sd.cost_ore)
		var wn: StringName = StringName(str(sd.tower.get("weapon", "")))
		var wi: int = content.weapon_index.get(wn, -1) - DefRanges.WEAPON_BASE
		if wi >= 0 and wi < content.weapons.size():
			_range[sd.def_id] = content.weapons[wi].range_m
	for d: int in params.missile_seen:
		_missile[d] = _missile[d] | SEEN_MISSILE
	for d: int in params.hangar_seen:
		_missile[d] = _missile[d] | SEEN_HANGAR
	var _s: Array[int] = [_m_id.resize(PlayerTable.SLOTS * MEM), _m_tick.resize(PlayerTable.SLOTS * MEM),
			_m_agl.resize(PlayerTable.SLOTS * MEM), _m_bear.resize(PlayerTable.SLOTS * MEM), _seen.resize(PlayerTable.SLOTS),
			_next.resize(PlayerTable.SLOTS), _structs.resize(PlayerTable.SLOTS), st_placed.resize(PlayerTable.SLOTS)]
	st_placed.fill(0)
	reset()


func reset() -> void:
	_m_id.fill(0)
	_m_tick.fill(0)
	_m_agl.fill(0.0)
	_m_bear.fill(Vector3.ZERO)
	_seen.fill(0)
	_next.fill(0)
	_structs.fill(-1)


## The weapon range of tower def `def_id` (0 for any other def).
func range_of(def_id: int) -> float:
	return _range[def_id] if def_id >= 0 and def_id < _range.size() else 0.0


## The seen bits of `slot` (SEEN_MISSILE).
func seen(slot: int) -> int:
	return _seen[slot]


## The think's contacts: enemy ships near an own Core / Outpost enter the attack memory (one entry per id, the oldest
## replaced); any sight of a `missile_seen` def sets SEEN_MISSILE. `core`: the slot's Core (unit direction, ZERO none).
func observe(slot: int, tick: int, v: SimView, perc: Perception, core: Vector3) -> void:
	var r: float = _p.attack_radius_m
	for k: int in perc.n_known:
		var s: int = perc.known[k]
		var d: int = perc.k_def[s]
		if DefRanges.kind_of(d) != DefRanges.K_SHIP or not perc.usable(s, tick) or perc.k_seen[s] != perc.last_refresh:
			continue
		_seen[slot] = _seen[slot] | _missile[d]
		var p: Vector3 = perc.k_pos[s]
		var up: Vector3 = p.normalized()
		if core == Vector3.ZERO or not _near_node(up, r):
			continue
		var bear: Vector3 = (up - core * core.dot(up))
		var agl: float = p.length() - Sphere.PLANET_RADIUS - v.terrain_height(up)
		_remember(slot, perc.k_id[s], tick, agl, bear.normalized() if bear.length_squared() > 0.0 else Vector3.ZERO)


func _near_node(up: Vector3, r_m: float) -> bool:
	var a: float = r_m / BuildPlanner.R
	var c2: float = 2.0 - 2.0 * cos(a)
	for i: int in _planner.own_n:
		var d: int = _planner.own_def[i]
		if (d == _core_def or d == _outpost_def) and _planner.own_dir[i].distance_squared_to(up) <= c2:
			return true
	return false


func _remember(slot: int, id: int, tick: int, agl: float, bear: Vector3) -> void:
	var base: int = slot * MEM
	var at: int = base
	for j: int in MEM:
		if _m_id[base + j] == id:
			at = base + j
			break
		if _m_tick[base + j] < _m_tick[at]:
			at = base + j
	_m_id[at] = id
	_m_tick[at] = tick
	_m_agl[at] = agl
	_m_bear[at] = bear


## The trigger of the Defence rule at `tick`; `n_structs` = the slot's finished own structures now (a drop since the
## last think is a loss); `hot` = the highest pressure / defence over the team's structure cells (EconomyCount.hot_ratio)
## above `tower_pressure` also triggers it.
func due(slot: int, tick: int, hot: float, n_structs: int) -> bool:
	var lost: bool = _structs[slot] >= 0 and n_structs < _structs[slot]
	_structs[slot] = n_structs
	if tick < _next[slot]:
		return false
	return lost or hot > _p.tower_pressure


## A tower of `slot` was accepted at `tick`: the trigger rests `tower_cooldown_s`.
func placed(slot: int, tick: int) -> void:
	_next[slot] = tick + _p.tower_cooldown_ticks
	st_placed[slot] += 1


## The tower def the memory asks for; `have` = the slot's own counts by def (sites included).
func tower_type(slot: int, tick: int, have: PackedInt32Array) -> int:
	var n: int = 0
	var low: int = 0
	var high: int = 0
	for j: int in MEM:
		var i: int = slot * MEM + j
		if _m_id[i] == 0 or tick - _m_tick[i] > _p.attack_memory_ticks:
			continue
		n += 1
		low += 1 if _m_agl[i] < _p.low_agl_m else 0
		high += 1 if _m_agl[i] > _p.high_agl_m else 0
	if n > 0 and 2 * low > n:
		return _p.tower_low
	if n > 0 and 2 * high > n:
		return _p.tower_high
	if (_seen[slot] & SEEN_MISSILE) != 0:
		return _p.tower_missile
	return _p.tower_high if have[_p.tower_high] < have[_p.tower_low] else _p.tower_low


## The best-scoring valid candidate for `def_id` around `asset` (unit direction); ZERO when none passes the pre-check.
func site(slot: int, def_id: int, asset: Vector3, core: Vector3, tick: int) -> Vector3:
	var ref: Vector3 = Vector3.UP if absf(asset.y) < _AXIS_PICK else Vector3.RIGHT
	var e1: Vector3 = ref.cross(asset).normalized()
	var e2: Vector3 = asset.cross(e1)
	var best: Vector3 = Vector3.ZERO
	var best_s: float = -INF
	for ring: int in _p.tower_rings:
		var t: float = float(ring) / float(maxi(_p.tower_rings - 1, 1))
		var ang: float = lerpf(_p.tower_r_min_m, _p.tower_r_max_m, t) / BuildPlanner.R
		for f: int in _p.tower_fan:
			var th: float = TAU * float(f) / float(_p.tower_fan)
			var off: Vector3 = e1 * cos(th) + e2 * sin(th)
			var c: Vector3 = (asset * cos(ang) + off * sin(ang)).normalized()
			if not _planner.accepts(def_id, c):
				continue
			var s: float = score(slot, def_id, c, off, core, tick)
			if s > best_s:
				best_s = s
				best = c
	return best


## 05 s7.5.1 score of candidate `c` whose bearing from the protected asset is the tangent unit vector `off`.
func score(slot: int, def_id: int, c: Vector3, off: Vector3, core: Vector3, tick: int) -> float:
	st_scored += 1
	var cov: float = 0.0
	var wsum: float = 0.0
	for j: int in MEM:
		var i: int = slot * MEM + j
		if _m_id[i] != 0 and tick - _m_tick[i] <= _p.attack_memory_ticks and _m_bear[i] != Vector3.ZERO:
			cov += _p.w_attack * maxf(0.0, off.dot(_m_bear[i]))
			wsum += _p.w_attack
	var foe: Vector3 = _planner.enemy_hint
	if foe != Vector3.ZERO and core != Vector3.ZERO:
		var b: Vector3 = foe - core * core.dot(foe)
		if b.length_squared() > 0.0:
			cov += _p.w_base * maxf(0.0, off.dot(b.normalized()))
			wsum += _p.w_base
	var s: float = cov / wsum if wsum > 0.0 else 0.0
	s += _p.supply_bonus if _planner.supplied(c) else _p.supply_malus
	return s + _in_range(def_id, c)


# value_w x the finished own value within the tower's range / value_per_ore, less overlap_w x the overlap
# (1 - d / 2 range, summed) with own towers of the same def.
func _in_range(def_id: int, c: Vector3) -> float:
	var rng: float = _range[def_id]
	var r2: float = rng * rng / (BuildPlanner.R2)
	var val: float = 0.0
	var ovl: float = 0.0
	for i: int in _planner.own_n:
		var d: int = _planner.own_def[i]
		var q: float = _planner.own_dir[i].distance_squared_to(c)
		if _planner.own_done[i] != 0 and q <= r2:
			val += _value[d]
		if d == def_id and rng > 0.0:
			ovl += maxf(0.0, 1.0 - sqrt(q) * BuildPlanner.R / (2.0 * rng))
	return _p.value_w * val / _p.value_per_ore - _p.overlap_w * ovl


## S4: per slot the memory, the seen bits, the cooldown and the structure count.
func write(b: StreamPeerBuffer) -> void:
	for i: int in _m_id.size():
		b.put_32(_m_id[i])
		b.put_32(_m_tick[i])
		b.put_float(_m_agl[i])
		b.put_float(_m_bear[i].x)
		b.put_float(_m_bear[i].y)
		b.put_float(_m_bear[i].z)
	for s: int in PlayerTable.SLOTS:
		b.put_u8(_seen[s])
		b.put_32(_next[s])
		b.put_32(_structs[s])


const BYTES: int = PlayerTable.SLOTS * MEM * 24 + PlayerTable.SLOTS * 9   ## `write`'s size


## False (state reset) when `b` holds fewer than BYTES.
func read(b: StreamPeerBuffer) -> bool:
	reset()
	if b.get_available_bytes() < BYTES:
		return false
	for i: int in _m_id.size():
		_m_id[i] = b.get_32()
		_m_tick[i] = b.get_32()
		_m_agl[i] = b.get_float()
		_m_bear[i] = Vector3(b.get_float(), b.get_float(), b.get_float())
	for s: int in PlayerTable.SLOTS:
		_seen[s] = b.get_u8()
		_next[s] = b.get_32()
		_structs[s] = b.get_32()
	return true
