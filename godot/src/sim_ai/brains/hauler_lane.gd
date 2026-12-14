class_name HaulerLane extends RefCounted
## The Hauler's low-layer lock (AI-15 review rounds 3-5): below the cruise band only one Hauler at a time works each
## approach lane. Ownership is one bit of `AiState`: a ship holds a lock exactly while `bflags`
## B_LOCK is set (S4: saved and restored with the ship); its stage `target` is the structure and `goal` its point. `take` is
## the only place that sets the bit (the final leg's start in `HaulerJobs._leg`, a landed start in `resume`) and `drop` the
## only one that clears it besides the order edge and `clear_slot` (both zero `bflags`). Every descent takes it (review round
## 5): a ferry leg (the spot beside the Extractor / Refinery), a TOW hook (`target` the wreck, the hover point over it) and
## a CAPTURE landing (`target` the relay, its pad). Another Hauler takes a lock only when no holder of its team has the same `target`
## and no holder's remaining lane (its position -> its point) lies within `lane_clear_m` of the new one (the ship -> its
## point). A Hauler that cannot take it holds on a ring of the lock distance at the cruise band and asks again. A holder
## flown by a player or an overlay gives its lock up (`HaulerJobs.interrupted`).
## `_low` is only an index of the holders (no decision reads anything but `AiState` through it): every `take` appends,
## every read drops the entries whose bit is clear, and it is rebuilt from `AiState` on the first use and after a load
## (`reset`, a new state object, time going back), so at every read it is exactly the ships with B_LOCK set, in the
## continuous and in the restored run alike (`test_hauler_restore.gd` counts the drift: 0). Order-insensitive.

const B_LOCK: int = 64   ## bflags: this ship holds its stage structure's low-layer lock (the value of AttackRun.F_DIVING: a Hauler never runs an AttackRun)

var clear_m: float = 0.0
var stats_scans: int = 0     ## rebuilds from AiState (first use, a load)
var _low: PackedInt32Array = PackedInt32Array()
var _tick: int = -1
var _state_id: int = 0


func _init(lane_clear_m: float) -> void:
	clear_m = lane_clear_m


## True while the ship in slot `s` holds a lock: the one predicate of `take`, `open` and the rebuild.
static func holds(st: AiState, s: int) -> bool:
	return (st.bflags[s] & B_LOCK) != 0


## The ship takes the lock of its stage structure (`target`, `goal` already set); idempotent.
func take(id: int, st: AiState) -> void:
	st.bflags[EntityId.slot(id)] |= B_LOCK
	if not _low.has(id):
		var _a: bool = _low.push_back(id)


## The ship in slot `s` holds no lock from here on (released, another job, an unlocked landing).
static func drop(st: AiState, s: int) -> void:
	st.bflags[s] &= ~B_LOCK


## The index is rebuilt at the next `sync` (the brain calls it after a load: `bind_rng`).
func reset() -> void:
	_state_id = 0


## Rebuilds the index from `st` when this is the first use, after `reset`, when time went back or the state object changed.
func sync(st: AiState, cls: int, tick: int) -> void:
	var sid: int = st.get_instance_id()
	if sid != _state_id or tick < _tick:
		_state_id = sid
		_low.clear()
		stats_scans += 1
		for o: int in st.cls.size():
			if st.cls[o] == cls and HaulerLane.holds(st, o):
				var _a: bool = _low.push_back(st.eid[o])
	_tick = tick


## True when no holder of the team of `id` but `id` works `sid` or has what is left of its lane (its position -> its point) within `clear_m` of
## the segment `from` -> `spot` (all on the ground radius of the holder's point: a lane is a ground strip). Stale entries
## are dropped as met.
func open(id: int, sid: int, from: Vector3, spot: Vector3, view: SimView, st: AiState) -> bool:
	var k: int = _low.size() - 1
	var ok: bool = true
	var team: int = view.team(id)   # a lock is a team's own arrangement: another team's Haulers are not known through it (05 s6)
	while k >= 0:
		var o: int = _low[k]
		var os: int = EntityId.slot(o)
		if not view.alive(o) or st.eid[os] != o or not HaulerLane.holds(st, os):
			_low[k] = _low[_low.size() - 1]
			var _r: int = _low.resize(_low.size() - 1)
		elif o != id and view.team(o) == team:
			var g: Vector3 = st.goal[os]
			var r: float = g.length()
			if st.target[os] == sid or HaulerLane.gap2(from.normalized() * r, spot.normalized() * r, view.pos(o).normalized() * r, g) < clear_m * clear_m:
				ok = false
		k -= 1
	return ok


## The squared distance between the segments a -> b and c -> d (no allocation).
static func gap2(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> float:
	var u: Vector3 = b - a
	var v: Vector3 = d - c
	var w: Vector3 = a - c
	var uu: float = u.length_squared()
	var vv: float = v.length_squared()
	var uv: float = u.dot(v)
	var den: float = uu * vv - uv * uv
	var sc: float = clampf((uv * v.dot(w) - vv * u.dot(w)) / den, 0.0, 1.0) if den > 0.0 else 0.0
	var tc: float = clampf((v.dot(w) + uv * sc) / vv, 0.0, 1.0) if vv > 0.0 else 0.0
	sc = clampf((uv * tc - u.dot(w)) / uu, 0.0, 1.0) if uu > 0.0 else 0.0
	return (w + u * sc - v * tc).length_squared()
