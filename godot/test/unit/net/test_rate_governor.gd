extends GdUnitTestSuite
## NET-09: RateGovernor thresholds, sustain spans, invariants G1-G3 and the interest / event knobs (04 s4.2).

const HZ: int = RateGovernor.TICK_HZ


## Feeds `ticks` accounts at `bps` bytes per second (spread evenly); returns the 1-based tick at which the level
## first became `target`, or -1.
func _run(g: RateGovernor, bps: int, ticks: int, target: int = -1) -> int:
	var hit: int = -1
	for i: int in ticks:
		var level: int = g.account(roundi(float(bps) / HZ))
		if level == target and hit < 0:
			hit = i + 1
	return hit


func test_constants_are_04_s4_2() -> void:
	assert_int(RateGovernor.REDUCE_BPS).is_equal(32000)
	assert_int(RateGovernor.CRITICAL_BPS).is_equal(40000)
	assert_int(RateGovernor.RECOVER_BPS).is_equal(24000)
	assert_int(RateGovernor.RTT_GROWTH_MS).is_equal(400)
	assert_int(RateGovernor.DROP_SPAN_TICKS).is_equal(2 * HZ)
	assert_int(RateGovernor.RECOVER_SPAN_TICKS).is_equal(5 * HZ)


func test_rate_is_the_last_second() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 30000, HZ)
	assert_int(g.rate_bps()).is_equal(30000)
	var _b: int = _run(g, 15000, HZ)
	assert_int(g.rate_bps()).is_equal(15000)


func test_steady_overload_drops_within_two_seconds() -> void:
	for bps: int in [33000, 36000, 39000]:
		var g: RateGovernor = RateGovernor.new()
		var at: int = _run(g, bps, 4 * HZ, RateGovernor.Level.REDUCED)
		assert_int(at).is_between(HZ + 1, 2 * HZ)
		assert_int(g.level).is_equal(RateGovernor.Level.REDUCED)
		assert_int(g.drops).is_equal(1)


func test_under_the_threshold_never_drops() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 31000, 20 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.NORMAL)
	assert_int(g.drops).is_equal(0)


func test_short_overload_does_not_drop() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 20000, 3 * HZ)
	var _b: int = _run(g, 36000, HZ)
	var _c: int = _run(g, 20000, 3 * HZ)
	assert_int(g.peak_level).is_equal(RateGovernor.Level.NORMAL)


func test_single_tick_burst_never_drops() -> void:                                # G1
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 30000, 2 * HZ)
	var _b: int = g.account(60000)
	var _c: int = _run(g, 30000, 5 * HZ)
	assert_int(g.peak_level).is_equal(RateGovernor.Level.NORMAL)


func test_above_40_kb_goes_critical() -> void:
	var g: RateGovernor = RateGovernor.new()
	var at: int = _run(g, 48000, 4 * HZ, RateGovernor.Level.CRITICAL)
	assert_int(at).is_between(HZ + 1, 2 * HZ)
	assert_int(g.peak_level).is_equal(RateGovernor.Level.CRITICAL)
	assert_int(g.critical_ticks).is_greater(0)


func test_recovers_after_five_seconds_under_budget() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 36000, 4 * HZ)
	var at: int = _run(g, 20000, 8 * HZ, RateGovernor.Level.NORMAL)
	assert_int(at).is_between(5 * HZ, 6 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.NORMAL)
	assert_int(g.reduced_ticks).is_greater(0)


func test_between_24_and_32_kb_holds_the_level() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 36000, 4 * HZ)
	var _b: int = _run(g, 27000, 30 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.REDUCED)


func test_interrupted_recovery_restarts() -> void:
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 36000, 4 * HZ)
	var _b: int = _run(g, 20000, 4 * HZ)
	var _c: int = _run(g, 30000, 2 * HZ)
	var _d: int = _run(g, 20000, 4 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.REDUCED)
	var _e: int = _run(g, 20000, 2 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.NORMAL)


func test_critical_recovers_straight_to_normal() -> void:                          # G2
	var g: RateGovernor = RateGovernor.new()
	var _a: int = _run(g, 48000, 4 * HZ)
	var seen: Array[int] = []
	for i: int in 8 * HZ:
		var level: int = g.account(600)
		if seen.is_empty() or seen.back() != level:
			seen.append(level)
	assert_array(seen).is_equal([RateGovernor.Level.CRITICAL, RateGovernor.Level.NORMAL])


func test_websocket_backlog_drops_at_once_and_blocks_recovery() -> void:
	var g: RateGovernor = RateGovernor.new()
	g.link_state(0, false)
	g.link_state(80, false)
	g.link_state(470, false)                       # +390: not yet
	assert_int(g.account(100)).is_equal(RateGovernor.Level.NORMAL)
	g.link_state(481, false)                       # +401
	assert_int(g.account(100)).is_equal(RateGovernor.Level.REDUCED)
	var _a: int = _run(g, 3000, 10 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.REDUCED)
	g.link_state(90, false)
	var _b: int = _run(g, 3000, 6 * HZ)
	assert_int(g.level).is_equal(RateGovernor.Level.NORMAL)
	g.link_state(90, true)
	assert_int(g.account(100)).is_equal(RateGovernor.Level.REDUCED)


func test_apply_sets_and_restores_the_knobs() -> void:
	var g: RateGovernor = RateGovernor.new()
	var cl: InterestClient = InterestClient.new(0, 0)
	var aud: EventAudience = EventAudience.new()
	var _a: int = _run(g, 36000, 3 * HZ)
	g.apply(cl, aud)
	assert_int(cl.b_period).is_equal(3)            # 10 Hz
	assert_int(cl.c_period).is_equal(30)           # 1 Hz
	assert_int(cl.a_cap).is_equal(InterestClient.A_CAP)
	assert_bool(aud.resend_shots).is_true()
	var _b: int = _run(g, 48000, 3 * HZ)
	g.apply(cl, aud)
	assert_int(cl.a_cap).is_equal(24)
	assert_bool(aud.resend_shots).is_false()
	g.reset()
	g.apply(cl, aud)
	assert_int(cl.a_cap).is_equal(InterestClient.A_CAP)
	assert_int(cl.b_period).is_equal(InterestClient.B_PERIOD)
	assert_int(cl.c_period).is_equal(InterestClient.C_PERIOD)
	assert_bool(aud.resend_shots).is_true()
	assert_int(g.rate_bps()).is_equal(0)
	assert_int(g.drops).is_equal(0)


func test_two_governors_are_independent() -> void:
	var busy: RateGovernor = RateGovernor.new()
	var idle: RateGovernor = RateGovernor.new()
	for i: int in 4 * HZ:
		var _a: int = busy.account(1200)
		var _b: int = idle.account(100)
	assert_int(busy.level).is_equal(RateGovernor.Level.REDUCED)
	assert_int(idle.level).is_equal(RateGovernor.Level.NORMAL)
	assert_int(idle.rate_bps()).is_equal(3000)


func test_shot_router_resend_off_sends_only_this_tick() -> void:
	var rig: EventRig = EventRig.new()
	var router: ShotRouter = ShotRouter.new()
	var shots: ShotBuffer = ShotBuffer.new()
	shots.clear(50)
	shots.add_q(EntityId.make(1, 1), 0, 7, 0, 0)
	var _ok: bool = rig.aud.roster.add(1, 1, 0, 0, 0)
	rig.aud.resend_shots = false
	router.route(50, shots, rig.aud)
	assert_int(rig.aud.shot_out.size()).is_equal(1)
	rig.aud.shot_out.clear()
	router.route(51, ShotBuffer.new(), rig.aud)
	assert_int(rig.aud.shot_out.size()).is_equal(0)
