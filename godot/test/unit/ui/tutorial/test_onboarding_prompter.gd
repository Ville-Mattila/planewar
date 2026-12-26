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


func _complete(p: OnboardingPrompter, s: OnboardingStep) -> void:
	if s.objective_id() != &"":
		if s.count < s.total:
			p.objective_progress(s.objective_id(), float(s.count) / float(s.total))
		else:
			p.objective_done(s.objective_id())
	elif s.pitch_probe:
		var _inv: bool = p.on_pitch(1.0)
	else:
		p.notify(s.done_on)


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


## Every beat of every mission done first, in reverse order: all signals before their steps. Only the pitch probe, which is
## never latched, waits, and it closes because the first ring is already behind the player.
func test_every_beat_done_early_in_reverse_order_never_stalls() -> void:
	for m: StringName in OnboardingBeats.mission_ids():
		var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.TOUCH, m)
		var steps: Array[OnboardingStep] = OnboardingBeats.steps(m)
		for i: int in range(steps.size() - 1, -1, -1):
			_complete(p, steps[i])
		assert_str(_step_id(p)).override_failure_message("%s stalls" % m).is_equal("")


## Each beat in turn done before all the others, then the rest in order: the first step still shows and the sequence ends.
func test_each_beat_done_first_then_the_rest_in_order_never_stalls() -> void:
	for m: StringName in OnboardingBeats.mission_ids():
		var steps: Array[OnboardingStep] = OnboardingBeats.steps(m)
		for early: int in steps.size():
			var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.TOUCH, m)
			_complete(p, steps[early])
			for i: int in steps.size():
				if i != early:
					if i == 0 and early != 0:     # doing a later beat early skips nothing before it
						assert_str(_step_id(p)).is_equal(String(steps[0].id))
					_complete(p, steps[i])
			assert_str(_step_id(p)).override_failure_message("%s: %s first stalls" % [m, steps[early].id]).is_equal("")


## Each transient beat never signalled at all: finishing every objective still ends the sequence, except a transient step
## with no objective after it (its own signal or "Skip this step" closes it).
func test_a_missed_transient_beat_closes_when_the_next_objective_is_done() -> void:
	for m: StringName in OnboardingBeats.mission_ids():
		var steps: Array[OnboardingStep] = OnboardingBeats.steps(m)
		var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.TOUCH, m)
		for s: OnboardingStep in steps:
			if s.objective_id() != &"":
				_complete(p, s)
		var last: OnboardingStep = steps[steps.size() - 1]
		assert_str(_step_id(p)).override_failure_message("%s stalls" % m) \
				.is_equal("" if last.objective_id() != &"" else String(last.id))


func test_gentle_pitch_then_rings_done_leaves_climb() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_take_off")
	var _inv: bool = p.on_pitch(0.4)
	assert_str(_step_id(p)).is_equal("climb")
	p.objective_progress(&"o_rings", 1.0 / 3.0)
	assert_str(_step_id(p)).is_equal("boost_ring")


func test_tower_possessed_before_the_queue_beat() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.GAMEPAD, &"m03_hands_off")
	for id: StringName in [&"o_release", &"o_solar", &"o_turret"]:
		p.objective_done(id)
	p.notify(&"event:possessed_tower")
	p.objective_done(&"o_queue")
	assert_str(_step_id(p)).is_equal("raiders")


func test_a_release_before_possessing_again_is_stale() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.GAMEPAD, &"m03_hands_off")
	p.notify(&"event:released_tower")
	p.notify(&"event:possessed_tower")
	for id: StringName in [&"o_release", &"o_solar", &"o_turret", &"o_queue", &"o_raiders"]:
		p.objective_done(id)
	assert_str(_step_id(p)).is_equal("release_tower")


func test_pull_back_shows_the_invert_note_for_a_while() -> void:
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new())
	p.objective_done(&"o_take_off")
	assert_bool(p.on_pitch(-0.9)).is_true()
	assert_str(String(p.note)).is_equal("ui.onboarding.invert_on")
	p.advance(5.9)
	assert_str(String(p.note)).is_not_equal("")
	p.advance(0.2)
	assert_str(String(p.note)).is_equal("")


func test_funnel_log_is_bounded() -> void:
	var log: FunnelLog = FunnelLog.new()
	log.permitted = true
	for i: int in 250:
		log.record({"n": i})
	assert_int(log.events().size()).is_equal(200)
	assert_int(int(str(log.events()[0]["n"]))).is_equal(50)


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
	assert_int(OnboardingSignals.KIND_STRUCTURE).is_equal(EntityStore.K_STRUCTURE)
	var view: ScriptedSimView = ScriptedSimView.new()
	view.add(7, 0, 0, 0)       # own ship (def < 256)
	view.add(8, 0, 1, 1)
	view.add(300, 300, 0, 0)   # own tower
	var events: Array[SimEvent] = []
	for row: Array in [[SimEvent.Kind.POSSESSED, 7, 0], [SimEvent.Kind.RELEASED, 7, 0], [SimEvent.Kind.POSSESSED, 300, 0],
			[SimEvent.Kind.RELEASED, 300, 0], [SimEvent.Kind.RELEASED, 300, 1], [SimEvent.Kind.LOCK_BROKEN, 8, 7],
			[SimEvent.Kind.LOCK_BROKEN, 7, 8]]:
		var e: SimEvent = SimEvent.new()
		e.kind = row[0]
		e.a = row[1]
		e.b = row[2]
		events.append(e)
	var kinds: KindView = KindView.new()
	kinds.inner = view
	assert_array(OnboardingSignals.from_events(events, kinds, 0)).contains_exactly(
			[&"event:possessed_tower", &"event:released_tower", &"event:lock_broken"])
	var p: OnboardingPrompter = _new_prompter(FunnelLog.new(), InputClass.Kind.TOUCH, &"m02_two_kill_speeds")
	p.objective_done(&"o_drones")
	p.objective_done(&"o_beacons")
	OnboardingSignals.feed(p, events, kinds, 0)
	assert_str(_step_id(p)).is_equal("rearm")


## The scripted view plus def_kind: ids below 256 are ships, the rest structures.
class KindView extends SimView:
	var inner: ScriptedSimView

	func def_kind(id: int) -> int:
		return EntityStore.K_SHIP if id < 256 else EntityStore.K_STRUCTURE

	func owner(id: int) -> int:
		return inner.owner(id)


func test_the_state_survives_a_json_round_trip_without_a_funnel_record() -> void:
	var a: OnboardingPrompter = OnboardingPrompter.new(&"m01_landfall", FunnelSink.new(), InputClass.Kind.POINTER)
	a.start()
	a.advance(50.0)
	a.objective_progress(&"o_rings", 0.34)
	a.notify(&"client:alert_jump")
	var log: FunnelLog = FunnelLog.new()
	log.permitted = true
	var b: OnboardingPrompter = OnboardingPrompter.new(&"m01_landfall", log, InputClass.Kind.POINTER)
	var state: Dictionary = JSON.parse_string(JSON.stringify(a.to_state()))
	assert_bool(b.from_state(state)).is_true()
	assert_array(log.events()).is_empty()
	assert_str(String(b.current().id)).is_equal(String(a.current().id))
	assert_int(b.level()).is_equal(OnboardingPrompter.Level.ARROW)
	b.advance(41.0)
	assert_int(b.level()).is_equal(OnboardingPrompter.Level.SKIP)
	assert_bool(b.from_state({})).is_false()
