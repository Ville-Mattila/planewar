extends GdUnitTestSuite
## AI-15 HaulerLane (review rounds 3 and 4): the low-layer lock of a structure's approach is one AiState bit (`bflags`
## B_LOCK), so a lane rebuilt from the state (first use, a load) decides as the one kept incrementally, and a ship in a
## stage step without the bit (a TOW hook, a CAPTURE landing) blocks neither.

const CLEAR: float = 200.0


func _rig() -> Dictionary:
	var w: SimWorld = Ai15Kit.world(61)
	var d: AiDriver = Ai15Kit.driver(w)
	var ids: PackedInt32Array = PackedInt32Array()
	for k: int in 3:
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(100.0 * float(k), 0.0), 150.0)
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	return {"w": w, "d": d, "ids": ids}


## Makes ship `id` a holder of structure `sid` with its point `g` in state `sub` (the state alone: no lane call).
func _hold(st: AiState, id: int, sid: int, g: Vector3, sub: int = HaulerJobs.S_FLY) -> void:
	var s: int = EntityId.slot(id)
	st.sub[s] = sub
	st.target[s] = sid
	st.goal[s] = g
	st.bflags[s] |= HaulerLane.B_LOCK


func test_the_lock_bit_is_free_of_the_haulers_other_bits() -> void:
	var used: int = HaulerJobs.B_DROP | HaulerJobs.B_DELIVERED | DartBrain.B_RTB_SENT | DartBrain.B_RUN_DONE | DartBrain.B_RESUMED \
			| AttackRun.F_BOOST | AttackRun.F_FLIP   # the two the Dart family's act reads
	assert_int(HaulerLane.B_LOCK & used).is_equal(0)
	assert_int(HaulerLane.B_LOCK).is_less(256)


func test_take_sets_the_bit_and_drop_clears_it() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	var s: int = EntityId.slot(ids[0])
	st.target[s] = 777
	st.goal[s] = g
	st.bflags[s] = HaulerJobs.B_DROP
	lane.sync(st, st.cls[s], 10)
	assert_bool(HaulerLane.holds(st, s)).is_false()
	lane.take(ids[0], st)
	lane.take(ids[0], st)   # idempotent
	assert_bool(HaulerLane.holds(st, s)).is_true()
	assert_int(st.bflags[s]).is_equal(HaulerJobs.B_DROP | HaulerLane.B_LOCK)
	assert_int(lane._low.size()).is_equal(1)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_false()
	HaulerLane.drop(st, s)
	assert_int(st.bflags[s]).is_equal(HaulerJobs.B_DROP)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_true()
	assert_int(lane._low.size()).is_equal(0)   # the stale entry was dropped on the read


func test_a_stage_step_without_the_bit_blocks_nothing_kept_or_rebuilt() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	var kept: HaulerLane = HaulerLane.new(CLEAR)
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	for sub: int in [HaulerJobs.S_GO, HaulerJobs.S_FLY]:   # a TOW hook (target = the wreck, goal = the last stage's), a CAPTURE landing
		var s: int = EntityId.slot(ids[0])
		st.sub[s] = sub
		st.target[s] = 777
		st.goal[s] = g
		var fresh: HaulerLane = HaulerLane.new(CLEAR)
		fresh.sync(st, st.cls[s], 500)
		assert_bool(kept.open(ids[1], 777, from, g, w.view(), st)).is_true()
		assert_bool(fresh.open(ids[1], 777, from, g, w.view(), st)).is_true()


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
	kept.take(ids[0], st)
	var fresh: HaulerLane = HaulerLane.new(CLEAR)
	fresh.sync(st, st.cls[EntityId.slot(ids[0])], 500)   # a restored driver: first use, later tick
	assert_int(fresh.stats_scans).is_equal(1)
	assert_bool(kept.open(ids[1], 777, from, g, w.view(), st)).is_equal(fresh.open(ids[1], 777, from, g, w.view(), st))
	assert_bool(fresh.open(ids[1], 777, from, g, w.view(), st)).is_false()
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 5)      # time went back (a load into this lane): it scans again
	assert_int(kept.stats_scans).is_equal(2)
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 6)
	assert_int(kept.stats_scans).is_equal(2)
	kept.reset()                                          # a load at the same or a later tick (`bind_rng`): again
	kept.sync(st, st.cls[EntityId.slot(ids[0])], 7)
	assert_int(kept.stats_scans).is_equal(3)
	assert_bool(kept.open(ids[1], 777, from, g, w.view(), st)).is_false()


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
	HaulerLane.drop(st, EntityId.slot(ids[0]))   # released
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_true()
	lane.take(ids[0], st)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_false()
	st.bflags[EntityId.slot(ids[0])] = 0   # handed another order (the order edge zeroes the flags)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_true()


func test_gap2_is_the_squared_distance_between_two_segments() -> void:
	var o: Vector3 = Vector3.ZERO
	assert_float(HaulerLane.gap2(o, Vector3(10, 0, 0), Vector3(5, 3, 0), Vector3(5, 9, 0))).is_equal_approx(9.0, 1.0e-4)      # end over the middle
	assert_float(HaulerLane.gap2(o, Vector3(10, 0, 0), Vector3(5, -4, 0), Vector3(5, 4, 0))).is_equal_approx(0.0, 1.0e-4)    # crossing
	assert_float(HaulerLane.gap2(o, Vector3(10, 0, 0), Vector3(13, 4, 0), Vector3(20, 4, 0))).is_equal_approx(25.0, 1.0e-4)  # past the end
	assert_float(HaulerLane.gap2(o, Vector3(10, 0, 0), Vector3(2, 2, 0), Vector3(8, 2, 0))).is_equal_approx(4.0, 1.0e-4)     # parallel
	assert_float(HaulerLane.gap2(o, o, Vector3(3, 4, 0), Vector3(3, 4, 0))).is_equal_approx(25.0, 1.0e-4)                    # two points


func test_a_holders_remaining_lane_blocks_a_lane_that_crosses_it() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var st: AiState = (r["d"] as AiDriver).state
	var ids: PackedInt32Array = r["ids"]
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	# the holder (at 0 / 0) is bound for a point 2,000 m east; a wreck hover point 1,000 m east lies on its way, 1,000 m from its point
	_hold(st, ids[0], 777, Ai15Kit.above(w, Ai15Kit.dir_at(2000.0, 0.0), 0.0))
	lane.sync(st, st.cls[EntityId.slot(ids[0])], 10)
	var hook: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(1000.0, 50.0), 25.0)
	assert_bool(lane.open(ids[1], 888, Ai15Kit.above(w, Ai15Kit.dir_at(1000.0, 600.0), 150.0), hook, w.view(), st)).is_false()
	var off: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(1000.0, 900.0), 25.0)   # 900 m off the holder's way
	assert_bool(lane.open(ids[1], 888, Ai15Kit.above(w, Ai15Kit.dir_at(1000.0, 1500.0), 150.0), off, w.view(), st)).is_true()


func test_a_holder_of_another_team_blocks_nothing() -> void:
	var r: Dictionary = _rig()
	var w: SimWorld = r["w"]
	var d: AiDriver = r["d"]
	var st: AiState = d.state
	var ids: PackedInt32Array = r["ids"]
	var foe: int = Ai15Kit.hauler(w, d, Ai15Kit.FOE, Ai15Kit.above(w, Ai15Kit.dir_at(500.0, 0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	var lane: HaulerLane = HaulerLane.new(CLEAR)
	var g: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(3000.0, 0.0), 0.0)
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(4000.0, 0.0), 150.0)
	_hold(st, foe, 777, g)
	lane.sync(st, st.cls[EntityId.slot(foe)], 10)
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_true()    # the foe's lock is not this team's knowledge
	assert_bool(lane.open(foe, 777, from, g, w.view(), st)).is_true()
	_hold(st, ids[0], 777, g)
	lane.take(ids[0], st)
	assert_bool(lane.open(foe, 777, from, g, w.view(), st)).is_true()       # nor ours the foe's
	assert_bool(lane.open(ids[1], 777, from, g, w.view(), st)).is_false()
