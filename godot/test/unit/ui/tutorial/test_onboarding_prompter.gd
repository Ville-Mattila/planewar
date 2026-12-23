extends GdUnitTestSuite
## UX-36: prompt escalation 20/45/90 s, step completion and funnel events (06 s12).

const M1: StringName = &"m01_landfall"


func _new_prompter(log: FunnelLog, kind: int = InputClass.Kind.TOUCH, mission: StringName = M1) -> OnboardingPrompter:
	log.permitted = true
	var p: OnboardingPrompter = OnboardingPrompter.new(mission, log, kind)
	p.start()
	return p


func _step_id(p: OnboardingPrompter) -> String:
	return String(p.current().id) if p.current() != null else ""


func test_escalation_at_20_45_90_seconds() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.advance(19.9)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.NONE)
	p.advance(0.1)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.PULSE)
	p.advance(25.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.ARROW)
	assert_bool(p.skip()).is_false()
	p.advance(45.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.SKIP)
	assert_bool(p.skip()).is_true()
	assert_str(_step_id(p)).is_equal("climb")
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.NONE)


func test_progress_resets_the_idle_clock() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_take_off")
	var _inv: bool = p.on_pitch(1.0)
	p.advance(44.0)
	p.objective_progress(&"o_rings", 1.0 / 3.0)
	assert_str(_step_id(p)).is_equal("boost_ring")
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.NONE)


func test_m1_gates_count_three_in_three_steps() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_take_off")
	var _inv: bool = p.on_pitch(0.8)
	for i: int in 3:
		assert_int(p.current().total).is_equal(3)
		p.objective_progress(&"o_rings", float(i + 1) / 3.0)
	assert_str(_step_id(p)).is_equal("uplink")


func test_single_step_waits_for_done_not_for_a_full_ratio() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_take_off")
	var _inv: bool = p.on_pitch(1.0)
	p.objective_done(&"o_rings")
	p.objective_progress(&"o_uplink", 1.0)
	assert_str(_step_id(p)).is_equal("uplink")
	p.objective_done(&"o_uplink")
	assert_str(_step_id(p)).is_equal("dock")


func test_early_objective_is_latched() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_rings")
	p.objective_done(&"o_take_off")
	var _inv: bool = p.on_pitch(1.0)
	assert_str(_step_id(p)).is_equal("uplink")


func test_release_beat_then_recover_need_two_releases() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	for id: StringName in [&"o_take_off", &"o_rings", &"o_uplink", &"o_dock"]:
		p.objective_done(id)
		if p.current() != null and p.current().pitch_probe:
			var _inv: bool = p.on_pitch(1.0)
	assert_str(_step_id(p)).is_equal("release")
	p.objective_progress(&"o_release", 0.5)
	assert_str(_step_id(p)).is_equal("recover")
	p.objective_done(&"o_release")
	assert_str(_step_id(p)).is_equal("camera")


func test_pitch_probe_needs_a_strong_input_and_reports_pull_back() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	assert_bool(p.on_pitch(-1.0)).is_false()          # not the probe step
	p.objective_done(&"o_take_off")
	assert_bool(p.on_pitch(-0.2)).is_false()
	assert_str(_step_id(p)).is_equal("climb")
	assert_bool(p.on_pitch(-0.9)).is_true()
	assert_str(_step_id(p)).is_equal("rings")


func test_transient_signals_count_only_on_their_step() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.GAMEPAD, &"m03_hands_off")
	p.notify(&"event:possessed")                       # early: forgotten
	for id: StringName in [&"o_release", &"o_solar", &"o_turret", &"o_queue"]:
		p.objective_done(id)
	assert_str(_step_id(p)).is_equal("possess")
	p.notify(&"event:possessed")
	assert_str(_step_id(p)).is_equal("raiders")


func test_gamepad_hold_skips_only_once_the_offer_shows() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.GAMEPAD)
	p.hold_skip(true)
	p.advance(5.0)
	assert_str(_step_id(p)).is_equal("take_off")
	p.hold_skip(false)
	p.advance(90.0)
	p.hold_skip(true)
	p.advance(0.3)
	assert_str(_step_id(p)).is_equal("take_off")
	p.advance(0.4)
	assert_str(_step_id(p)).is_equal("climb")


func test_funnel_events_start_end_and_input_class() -> void:
	var log: FunnelLog = FunnelLog.new()
	var p: OnboardingPrompter = _new_prompter(log)
	p.advance(3.0)
	p.set_input_class(InputClass.Kind.GAMEPAD)
	p.objective_done(&"o_take_off")
	p.advance(90.0)
	var _ok: bool = p.skip()
	p.finish("completed")
	p.finish("completed")
	var ev: Array[Dictionary] = log.drain()
	var names: Array[String] = []
	for e: Dictionary in ev:
		names.append("%s %s %s" % [e["event"], e.get("step", "-"), e["phase"]])
	assert_array(names).contains_exactly(["onboarding_mission - start", "onboarding_step take_off start",
			"onboarding_step take_off end", "onboarding_step climb start", "onboarding_step climb end",
			"onboarding_step rings start", "onboarding_step rings end", "onboarding_mission - end"])
	assert_str(str(ev[1]["input_class"])).is_equal("touch")
	assert_str(str(ev[2]["input_class"])).is_equal("gamepad")
	assert_str(str(ev[2]["result"])).is_equal("done")
	assert_float(float(str(ev[2]["dur_s"]))).is_equal_approx(3.0, 0.001)
	assert_str(str(ev[4]["result"])).is_equal("skipped")
	assert_str(str(ev[6]["result"])).is_equal("abandoned")
	assert_str(str(ev[7]["result"])).is_equal("completed")
	assert_array(log.events()).is_empty()


func test_records_nothing_without_permission() -> void:
	var log: FunnelLog = FunnelLog.new()
	var p: OnboardingPrompter = OnboardingPrompter.new(M1, log, InputClass.Kind.TOUCH)
	p.start()
	p.finish("quit")
	assert_array(log.events()).is_empty()
	FunnelSink.new().record({})


func test_unknown_mission_stays_idle() -> void:
	var log: FunnelLog = FunnelLog.new()
	var p: OnboardingPrompter = _new_prompter(log, InputClass.Kind.TOUCH, &"m99_none")
	p.advance(100.0)
	assert_object(p.current()).is_null()
	assert_array(log.events()).is_empty()


func test_signals_from_events() -> void:
	var view: ScriptedSimView = ScriptedSimView.new()
	view.add(7, 0, 0, 0)
	view.add(8, 0, 1, 1)
	var events: Array[SimEvent] = []
	for row: Array in [[SimEvent.Kind.POSSESSED, 7, 0], [SimEvent.Kind.RELEASED, 7, 0], [SimEvent.Kind.RELEASED, 8, 1],
			[SimEvent.Kind.LOCK_BROKEN, 8, 7], [SimEvent.Kind.LOCK_BROKEN, 7, 8]]:
		var e: SimEvent = SimEvent.new()
		e.kind = row[0]
		e.a = row[1]
		e.b = row[2]
		events.append(e)
	assert_array(OnboardingSignals.from_events(events, view, 0)).contains_exactly(
			[&"event:possessed", &"event:released", &"event:lock_broken"])
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.TOUCH, &"m02_two_kill_speeds")
	p.objective_done(&"o_drones")
	p.objective_done(&"o_beacons")
	OnboardingSignals.feed(p, events, view, 0)
	assert_str(_step_id(p)).is_equal("rearm")
