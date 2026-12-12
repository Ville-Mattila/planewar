class_name HaulerLane extends RefCounted
## The Hauler's low-layer lock (AI-15 review round 3): below the cruise band near structures only one Hauler at a time works
## each approach. A Hauler holds the lock from the start of its final leg (`sub` 1-5: S_GO, S_DOWN, S_FLY, S_UP, S_AROUND, with
## its stage `goal`) to the end of its climb-out; another Hauler takes it only when no holder has this structure as its stage
## `target` and no holder's point lies within `lane_clear_m` of the new approach (the segment from the lock distance to the
## spot). A Hauler that cannot take it holds on a ring of the lock distance at the cruise band (the shaped pipeline, Separation
## and PULL_UP on) and asks again on its next choice think. Everything decided from `AiState` (S4): the holder list `_low` is
## a cache of the ships whose state says they hold; entries are checked on every read (alive, registered, `sub`, `goal`), the
## list is order-insensitive, and it is rebuilt from `AiState` on the first use and whenever time or the state object changes
## (a load), so a restored driver decides as the continuous one.

const SUB_FIRST: int = 1   ## HaulerJobs.S_GO .. S_AROUND (`test_hauler_params_picker.gd` pins the two ends)
const SUB_LAST: int = 5

var clear_m: float = 0.0
var stats_scans: int = 0     ## rebuilds from AiState (first use, a load)
var _low: PackedInt32Array = PackedInt32Array()
var _tick: int = -1
var _state_id: int = 0


func _init(lane_clear_m: float) -> void:
	clear_m = lane_clear_m


## Rebuilds `_low` from `st` when this is the first use, time went back, or the state object changed (a load).
func sync(st: AiState, cls: int, tick: int) -> void:
	var sid: int = st.get_instance_id()
	if sid != _state_id or tick < _tick:
		_state_id = sid
		_low.clear()
		stats_scans += 1
		for o: int in st.cls.size():
			if st.cls[o] == cls and _holds(st, o):
				var _a: bool = _low.push_back(st.eid[o])
	_tick = tick


func _holds(st: AiState, os: int) -> bool:
	return st.sub[os] >= SUB_FIRST and st.sub[os] <= SUB_LAST and st.goal[os] != Vector3.ZERO and st.target[os] != 0


## The ship takes the lock (its state was just set); idempotent.
func add(id: int) -> void:
	if not _low.has(id):
		var _a: bool = _low.push_back(id)


## True when no holder but `id` works structure `sid` or has its point within `clear_m` of the segment `from` -> `spot`
## (both on the ground radius of the holder's point: the lane is a ground strip). Stale entries are dropped as met.
func open(id: int, sid: int, from: Vector3, spot: Vector3, view: SimView, st: AiState) -> bool:
	var k: int = _low.size() - 1
	var ok: bool = true
	while k >= 0:
		var o: int = _low[k]
		var os: int = EntityId.slot(o)
		if not view.alive(o) or st.eid[os] != o or not _holds(st, os):
			_low[k] = _low[_low.size() - 1]
			var _r: int = _low.resize(_low.size() - 1)
		elif o != id:
			var g: Vector3 = st.goal[os]
			if st.target[os] == sid:
				ok = false
			else:
				var f: Vector3 = from.normalized() * g.length()
				var near: Vector3 = Geometry3D.get_closest_point_to_segment(g, f, spot.normalized() * g.length())
				if near.distance_squared_to(g) < clear_m * clear_m:
					ok = false
		k -= 1
	return ok
