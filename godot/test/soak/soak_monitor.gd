class_name SoakMonitor
extends RefCounted
## TA-34: the soak's correctness checks on a running SimWorld: no NaN / infinity in any live entity, projectile or
## stockpile, no stall (units moved during every sim-minute) and no silent bot (every Commander bot thought during
## every sim-minute). Also keeps the peak population, in total and of the fullest player (the caps are per player).

const SAMPLE_TICKS: int = 30           ## displacement and per-player counts are sampled once per sim-second
const MIN_MOVED_M: float = 1.0         ## a sim-minute in which all units together moved less is a stall

var peak_ships: int = 0
var peak_ground: int = 0
var peak_structures: int = 0
var peak_projectiles: int = 0
var peak_wrecks: int = 0
var peak_player_units: int = 0         ## ships + ground of one player
var peak_player_structures: int = 0
var moved_m: float = 0.0               ## since the last `take_moved`
var min_moved_m: float = MIN_MOVED_M   ## the stall line (the test raises it)

var _last_pos: PackedVector3Array = PackedVector3Array()
var _last_gen: PackedInt32Array = PackedInt32Array()
var _bot_last: PackedInt32Array = PackedInt32Array()   ## per slot: the tick of its latest think seen
var _bot_thought: PackedByteArray = PackedByteArray()  ## per slot: it thought since the last `take_silent_bots`


func _init() -> void:
	var _a: int = _last_pos.resize(EntityStore.SLOT_COUNT)
	var _b: int = _last_gen.resize(EntityStore.SLOT_COUNT)
	var _c: int = _bot_last.resize(PlayerTable.SLOTS)
	var _d: int = _bot_thought.resize(PlayerTable.SLOTS)
	forget()


## Drops the samples of the old world (a new match). What this sim-minute has seen so far stays: a match that ends
## just before a minute boundary must not look like a minute without movement.
func forget() -> void:
	_last_gen.fill(-1)
	_bot_last.fill(0)


## The first non-finite value found, as a message; empty when the world is finite.
func non_finite(w: SimWorld) -> String:
	var st: EntityStore = w.store()
	for list: PackedInt32Array in [st.ships, st.ground, st.structures, st.wrecks]:
		for s: int in list:
			if not (st.pos[s].is_finite() and st.vel[s].is_finite() and st.fwd[s].is_finite() and st.up[s].is_finite()
					and is_finite(st.hp[s]) and is_finite(st.fuel[s])):
				return "non-finite entity slot %d kind %d def %d at tick %d" % [s, st.kind[s], st.def_id[s], w.tick()]
	var ps: ProjectileStore = w.projectiles()
	for i: int in ps.live:
		if not (ps.pos[i].is_finite() and ps.vel[i].is_finite()):
			return "non-finite projectile %d at tick %d" % [i, w.tick()]
	return ""


## Non-finite power figures of `teams` as a message; empty when finite.
func non_finite_teams(w: SimWorld, teams: PackedInt32Array) -> String:
	for t: int in teams:
		var v: TeamStateView = w.view().team_state(t)
		if not (is_finite(v.power_supply) and is_finite(v.power_demand)):
			return "non-finite power of team %d at tick %d" % [t, w.tick()]
	return ""


## Call once per tick: peaks every tick, unit displacement every `MOVE_SAMPLE_TICKS`.
func observe(w: SimWorld) -> void:
	var st: EntityStore = w.store()
	peak_ships = maxi(peak_ships, st.ships.size())
	peak_ground = maxi(peak_ground, st.ground.size())
	peak_structures = maxi(peak_structures, st.structures.size())
	peak_projectiles = maxi(peak_projectiles, w.projectiles().live_count())
	peak_wrecks = maxi(peak_wrecks, st.wrecks.size())
	if w.tick() % SAMPLE_TICKS != 0:
		return
	for list: PackedInt32Array in [st.ships, st.ground]:
		for s: int in list:
			if _last_gen[s] == st.generation[s]:
				moved_m += _last_pos[s].distance_to(st.pos[s])
			_last_gen[s] = st.generation[s]
			_last_pos[s] = st.pos[s]
	_count_players(st)


## Call once per tick. A bot's think refills its command governor, which keeps the tick (`CommandGovernor._last`, read
## here because the driver only counts the thinks of all bots together).
func observe_bots(d: AiDriver, slots: PackedInt32Array) -> void:
	var brain: CommanderBrain = d.bot_brain() as CommanderBrain
	if brain == null or brain.governor == null:
		return
	for s: int in slots:
		if brain.governor._last[s] != _bot_last[s]:
			_bot_last[s] = brain.governor._last[s]
			_bot_thought[s] = 1


## The slots of `slots` that did not think since the last call.
func take_silent_bots(slots: PackedInt32Array) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for s: int in slots:
		if _bot_thought[s] == 0:
			var _a: bool = out.push_back(s)
	_bot_thought.fill(0)
	return out


func _count_players(st: EntityStore) -> void:
	var units: PackedInt32Array = PackedInt32Array()
	var structures: PackedInt32Array = PackedInt32Array()
	var _a: int = units.resize(PlayerTable.SLOTS)
	var _b: int = structures.resize(PlayerTable.SLOTS)
	for list: PackedInt32Array in [st.ships, st.ground]:
		for s: int in list:
			if st.owner[s] < PlayerTable.SLOTS:
				units[st.owner[s]] += 1
	for s: int in st.structures:
		if st.owner[s] < PlayerTable.SLOTS:
			structures[st.owner[s]] += 1
	for p: int in PlayerTable.SLOTS:
		peak_player_units = maxi(peak_player_units, units[p])
		peak_player_structures = maxi(peak_player_structures, structures[p])


## The metres moved since the last call.
func take_moved() -> float:
	var m: float = moved_m
	moved_m = 0.0
	return m


## Nearest-rank percentile `q` (0..1) of `values`; 0 when empty.
static func percentile(values: PackedInt32Array, q: float) -> int:
	if values.is_empty():
		return 0
	var sorted: PackedInt32Array = values.duplicate()
	sorted.sort()
	return sorted[mini(int(float(sorted.size()) * q), sorted.size() - 1)]
