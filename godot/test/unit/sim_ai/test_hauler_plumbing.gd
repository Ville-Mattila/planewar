extends GdUnitTestSuite
## AI-15 plumbing: the LandingPilot point / open-pad landings, the AiBrain salvage hooks and their routing in AiDriver, the
## CommandSink head forwards, the AiState flags (R0 B.11 A-61, B.20 A-108).


func test_ai_state_land_flags_are_distinct_new_bits() -> void:
	var seen: int = AiState.LAND_FOREIGN | AiState.LAND_BUSY
	assert_int(AiState.LAND_OPEN & seen).is_equal(0)
	assert_int(AiState.LAND_POINT & (seen | AiState.LAND_OPEN)).is_equal(0)


func test_the_base_brain_hears_no_salvage() -> void:
	var b: AiBrain = AiBrain.new()
	assert_bool(b.hears_salvage()).is_false()
	assert_bool(b.on_salvage(1, SimEvent.new(), AiState.new())).is_false()


func test_the_driver_hands_salvage_delivered_to_the_hauler_only() -> void:
	var w: SimWorld = Ai15Kit.world(9)
	var d: AiDriver = Ai15Kit.driver(w)
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	var s: int = EntityId.slot(h)
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.SALVAGE_DELIVERED
	ev.a = h
	d.on_event(ev)
	assert_int(d.state.bflags[s] & HaulerJobs.B_DELIVERED).is_not_equal(0)
	var other: SimEvent = SimEvent.new()
	other.kind = SimEvent.Kind.SALVAGE_DELIVERED
	other.a = 0
	d.on_event(other)   # a ship the driver does not know: no crash, no flag anywhere
	assert_int(d.state.bflags[s] & HaulerJobs.B_DELIVERED).is_not_equal(0)


func test_the_point_landing_stores_the_point_and_reads_touchdown() -> void:
	var w: SimWorld = Ai15Kit.world(9)
	var d: AiDriver = Ai15Kit.driver(w)
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	var s: int = EntityId.slot(h)
	var lp: LandingPilot = Ai15Kit.brain_of(d).modes.landing
	var at: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(500.0), 0.0)
	lp.begin_point(h, at, d.state)
	assert_vector(d.state.goal[s]).is_equal(at)
	assert_int(d.state.land_flags[s] & AiState.LAND_POINT).is_not_equal(0)
	assert_bool(lp.on_point(h, w.view(), d.state, 1.0)).is_false()   # 500 m away, 150 m up
	lp.begin_open(h, 1234, d.state)
	assert_int(d.state.land_flags[s]).is_equal(AiState.LAND_OPEN)


func test_the_sink_counts_and_forwards_head_calls() -> void:
	var sink: CommandSink = CommandSink.new()
	assert_bool(sink.complete_head(1)).is_false()   # unbound: refused, counted
	assert_bool(sink.fail_head(1, 0)).is_false()
	assert_int(sink.heads).is_equal(2)
	sink.reset_counters()
	assert_int(sink.heads).is_equal(0)
