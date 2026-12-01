extends GdUnitTestSuite
## AI-53 contract tests (sim_ai/MODULE.md AiState, sim_ai/brains/MODULE.md DartParams / DartModes, DB9): AiState FORMAT 9
## round-trips the orbit integrator `orbit_i` (FORMAT 8 refused), `DartParams.hold_speed` reads the optional
## `guidance.hold_orbit_speed_mps` (absent: the ship's v_cruise), `think_s`, and the orbit integrator is inward only.


func test_ai_state_format9_round_trips_orbit_i_and_refuses_format8() -> void:
	assert_int(AiState.FORMAT).is_equal(9)
	var st: AiState = AiState.new(32)
	st.cls[5] = 1
	st.eid[5] = EntityId.make(5, 1)
	st.orbit_i[5] = -0.375
	st.rtb_floor[5] = 0.25
	st.hits.tick[5] = 99                                   # the hit record follows orbit_i
	var bytes: PackedByteArray = st.serialize()
	var r: AiState = AiState.new(32)
	assert_bool(r.deserialize(bytes)).is_true()
	assert_float(r.orbit_i[5]).is_equal(-0.375)
	assert_float(r.rtb_floor[5]).is_equal(0.25)
	assert_int(r.hits.tick[5]).is_equal(99)
	assert_bool(r.serialize() == bytes).is_true()
	r.clear_slot(5)
	assert_float(r.orbit_i[5]).is_equal(0.0)
	var old: PackedByteArray = bytes.duplicate()
	old[0] = 8                                             # a FORMAT 8 blob (AI-16) is refused, state cleared
	assert_bool(r.deserialize(old)).is_false()
	assert_int(r.registered_count()).is_equal(0)


func test_record_min_counts_the_orbit_float() -> void:
	var st: AiState = AiState.new(8)
	st.cls[2] = 0
	st.eid[2] = EntityId.make(2, 1)
	var b: PackedByteArray = st.serialize()
	assert_int(b.size()).is_equal(1 + 4 + 4 + AiState.RECORD_MIN + 4)   # header, one record with an empty path, no claims
	assert_int(AiState.RECORD_MIN).is_equal(297)


func test_dart_params_read_the_hold_orbit_speed_and_fall_back_to_v_cruise() -> void:
	var c: ContentSet = Ai16Kit.content()                   # the shipped defs
	var dart: ShipDef = OrbitKit.ship(c, &"dart")
	var ap: Dictionary = BridgeParams.autopilot_raw(c, &"ap_dart")
	var p: DartParams = DartParams.from_content(ap, dart, c)
	assert_object(p).is_not_null()
	var g: Dictionary = DartParams.block(ap, "guidance")
	assert_float(p.hold_speed).is_equal(float(g["hold_orbit_speed_mps"]))
	assert_float(p.hold_speed).is_less(dart.v_cruise)       # the Dart cannot hold 250 m at v_cruise (AI-51 review)
	assert_float(p.think_s).is_equal_approx(float(p.think_ticks) / float(p.tick_hz), 1e-6)
	var bare: Dictionary = ap.duplicate(true)
	var _e: bool = (bare["guidance"] as Dictionary).erase("hold_orbit_speed_mps")
	var q: DartParams = DartParams.from_content(bare, dart, c)
	assert_object(q).is_not_null()                          # required with the block (R0 A-172); the absent-key fallback is kept for old saves / fixtures
	assert_float(q.hold_speed).is_equal(dart.v_cruise)
	for id: StringName in [&"lancer", &"bomber", &"scout"]:
		var sd: ShipDef = OrbitKit.ship(c, id)
		var cp: DartParams = DartParams.from_content(BridgeParams.autopilot_raw(c, sd.autopilot), sd, c)
		assert_float(cp.hold_speed).is_greater(0.0)
		assert_float(cp.hold_speed).is_less_equal(sd.v_cruise)


func test_the_move_sub_steps_are_distinct_and_not_zero() -> void:
	assert_int(DartModes.MOVE_ENTRY).is_not_equal(0)
	assert_int(DartModes.MOVE_ORBIT).is_not_equal(0)
	assert_int(DartModes.MOVE_ENTRY).is_not_equal(DartModes.MOVE_ORBIT)


# DB9: the orbit integrator only ever biases inward (in [-0.5, 0]) and is cleared when the orbit starts; over a HOLD entered from
# inside the circle (e > 0 the whole way out) it never winds up, and in the held orbit it carries the turn lag (< 0).
func test_the_orbit_integrator_is_inward_only_and_carries_the_turn_lag() -> void:
	var c: ContentSet = Ai16Kit.content()
	var w: SimWorld = OrbitKit.world(c, &"dart")
	var centre_dir: Vector3 = Vector3(1, 0, 0)
	var id: int = OrbitKit.spawn(w, c, &"dart", centre_dir, 20.0, 80.0)
	var centre: Vector3 = DartKit.above(w, centre_dir, 80.0)
	OrbitKit.order(w, id, OrderSpec.make(OrderSpec.Kind.HOLD, 0, centre))
	var st: AiState = (w._hook as AiDriver).state
	var s: int = EntityId.slot(id)
	var hi: float = -INF
	for k: int in 90 * OrbitKit.HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		hi = maxf(hi, st.orbit_i[s])
	assert_float(hi).is_less_equal(0.0)
	assert_float(st.orbit_i[s]).is_less(0.0)
	assert_float(st.orbit_i[s]).is_greater_equal(-0.5)
	assert_int(w.view().ai_tag(id)).is_equal(AiTag.Tag.HOLD)
