extends GdUnitTestSuite
## AI-15 HaulerLane (review round 3): the low-layer lock of a structure's approach is decided from AiState alone, so a lane
## rebuilt from the state (first use, a load) decides as the one kept incrementally.

const CLEAR: float = 200.0


func _rig() -> Dictionary:
	var w: SimWorld = Ai15Kit.world(61)
	var d: AiDriver = Ai15Kit.driver(w)
	var ids: PackedInt32Array = PackedInt32Array()
	for k: int in 3:
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(100.0 * float(k), 0.0), 150.0)
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	return {"w": w, "d": d, "ids": ids}


## Makes ship `id` a holder of structure `sid` with its point `g` in state `sub`.
func _hold(st: AiState, id: int, sid: int, g: Vector3, sub: int = HaulerJobs.S_FLY) -> void:
	var s: int = EntityId.slot(id)
	st.sub[s] = sub
	st.target[s] = sid
	st.goal[s] = g


func test_the_sub_range_is_the_jobs_range() -> void:
	assert_int(HaulerLane.SUB_FIRST).is_equal(HaulerJobs.S_GO)
	assert_int(HaulerLane.SUB_LAST).is_equal(HaulerJobs.S_AROUND)


func test_a_structure_with_a_holder_is_taken_a_far_one_is_free() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var far: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(0.0, 3000.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	_hold(st, ids[0], 777, g)
	lane.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_false()                 # the same structure
	assert_bool(lane.open(ids[0], 777, from, g, w.view(), st)).is_true()                  # the holder itself
	assert_bool(lane.open(ids[1], 888, from, far, w.view(), st)).is_true()               # another structure, far lane


func test_a_holder_near_the_new_lane_blocks_it() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	var mine: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(2000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3400.0, 0.0), 150.0)
	_hold(st, ids[0], 777, Ai15Kit.above(w, Ai15Kit.dir_at(2800.0, 100.0), 0.0))   # 100 m off my lane
	lane.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	assert_bool(lane.open(ids[1], 888, from, mine, w.view(), st)).is_false()
	_hold(st, ids[0], 777, Ai15Kit.above(w, Ai15Kit.dir_at(2800.0, 600.0), 0.0))    # 600 m off
	assert_bool(lane.open(ids[1], 888, from, mine, w.view(), st)).is_true()


func test_a_rebuilt_lane_decides_as_the_kept_one() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	_hold(st, ids[0], 777, g, HaulerJobs.S_UP)
	var kept: HaulerLane = HaulerLane.new(CLEAR)
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	kept.add(ids[0])
	var fresh: HaulerLane = HaulerLane.new(CLEAR)
	fresh.sync(st, st.cls[EntityId.slot(ids[0])], 500)   # a restored driver: first use, later tick
	assert_int(fresh.stats_scans).is_equal(1)
	assert_bool(kept.open(ids[1], 777, from, g, w.view(), st)).is_equal(fresh.open(ids[1], 777, from, g, w.view(), st))
	assert_bool(fresh.open(ids[1], 777, from, g, w.view(), st)).is_false()
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 5)      # time went back (a load into this lane): it scans again
	assert_int(kept.stats_scans).is_equal(2)


func test_a_ship_that_stopped_holding_frees_the_structure() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	_hold(st, ids[0], 777, g)
	lane.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_false()
	st.sub[EntityId.slot(ids[0])] = 0   # released (or handed another order)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_true()
