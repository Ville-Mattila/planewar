extends GdUnitTestSuite
## GD-29: the event-driven objective kinds, each driven by a scripted SimView and hand-built SimEvents.

const DONE: int = ObjectiveState.Status.DONE
const FAILED: int = ObjectiveState.Status.FAILED
const PENDING: int = ObjectiveState.Status.PENDING


func _landing(grade: int, manual: bool) -> Array[SimEvent]:
	return MissionHarness.ev(SimEvent.Kind.LANDING, 7, 9, 0, Vector3.ZERO, 0.0, PackedByteArray([grade, 200, 1 if manual else 0, 0, 0]))


func test_take_off_needs_the_players_ship_to_launch() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "TAKE_OFF"}])
	h.view.add(7, MissionHarness.DART, 1, 1)
	h.step(MissionHarness.ev(SimEvent.Kind.LAUNCHED, 7, 9, 1))
	assert_int(h.state().status).is_equal(PENDING)
	h.view.add(8, MissionHarness.DART, 0, 0)
	h.step(MissionHarness.ev(SimEvent.Kind.LAUNCHED, 8, 9, 0))
	assert_int(h.state().status).is_equal(DONE)


func test_land_mode_any_accepts_auto_and_manual_but_not_a_crash() -> void:
	for manual: bool in [false, true]:
		var h: MissionHarness = MissionHarness.make([{"kind": "LAND", "params": {"mode": "any"}}])
		h.view.add(7, MissionHarness.DART, 0, 0)
		h.step(_landing(0, manual))
		assert_int(h.state().status).is_equal(PENDING)
		h.step(_landing(6 if not manual else 3, manual))
		assert_int(h.state().status).is_equal(DONE)


func test_land_mode_manual_and_auto_are_exclusive() -> void:
	var m: MissionHarness = MissionHarness.make([{"kind": "LAND", "params": {"mode": "manual"}}])
	m.view.add(7, MissionHarness.DART, 0, 0)
	m.step(_landing(6, false))
	assert_int(m.state().status).is_equal(PENDING)
	m.step(_landing(3, true))
	assert_int(m.state().status).is_equal(DONE)
	var a: MissionHarness = MissionHarness.make([{"kind": "LAND", "params": {"mode": "auto"}}])
	a.view.add(7, MissionHarness.DART, 0, 0)
	a.step(_landing(3, true))
	assert_int(a.state().status).is_equal(PENDING)
	a.step(_landing(6, false))
	assert_int(a.state().status).is_equal(DONE)


func test_land_min_grade_needs_a_manual_landing_at_or_above_it() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "LAND", "params": {"mode": "any", "min_grade": "CLEAN"}}])
	h.view.add(7, MissionHarness.DART, 0, 0)
	h.step(_landing(6, false))
	h.step(_landing(3, true))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(_landing(5, true))
	assert_int(h.state().status).is_equal(DONE)


func test_destroy_counts_enemy_kills_of_a_def_and_ignores_own_losses() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "DESTROY", "params": {"def": "dart", "count": 2}}])
	h.view.add(1, MissionHarness.DART, 0, 0)
	h.view.add(2, MissionHarness.DART, 1, 1)
	h.view.add(3, MissionHarness.HARVESTER, 1, 1)
	h.view.add(4, MissionHarness.DART, 1, 1)
	h.view.add(9, MissionHarness.DART, 0, 0)
	h.step()
	h.view.kill(3)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 3, 1, 1))
	assert_float(h.state().progress).is_equal(0.0)
	h.view.kill(9)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 9, 2, 0))
	assert_float(h.state().progress).is_equal(0.0)
	h.view.kill(2)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 2, 1, 1))
	assert_float(h.state().progress).is_equal_approx(0.5, 0.001)
	h.view.kill(4)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 4, 1, 1))
	assert_int(h.state().status).is_equal(DONE)


func test_destroy_near_feature_and_owner_filter_pick_one_core() -> void:
	var p: Dictionary = {"def": "core", "owner": 1, "near_feature": "relay_site", "radius_m": 100}
	var h: MissionHarness = MissionHarness.make([{"kind": "DESTROY", "params": p}])
	h.view.add(1, MissionHarness.DART, 0, 0)
	h.view.add(2, MissionHarness.CORE, 1, 1, Vector3(5000.0, 0.0, 0.0))
	h.view.add(3, MissionHarness.CORE, 1, 1, Vector3(500.0, 0.0, 0.0))
	h.step()
	h.view.kill(2)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 2, 1, 1, Vector3(5000.0, 0.0, 0.0)))
	assert_int(h.state().status).is_equal(PENDING)
	h.view.kill(3)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 3, 1, 1, Vector3(500.0, 0.0, 0.0)))
	assert_int(h.state().status).is_equal(DONE)


func test_pilot_tagged_destroy_needs_the_players_own_hands_unless_pilot_assist_is_on() -> void:
	for assist: bool in [false, true]:
		var o: Dictionary = {"kind": "DESTROY", "assist": "pilot", "params": {"def": "dart"}}
		var h: MissionHarness = MissionHarness.make([o])
		h.runtime.set_assists(PackedStringArray(["pilot"]) if assist else PackedStringArray())
		h.view.add(1, MissionHarness.DART, 0, 0)    # a wingman: same team, nobody possessing it
		h.view.add(2, MissionHarness.DART, 1, 1)
		h.view.add(3, MissionHarness.DART, 1, 1)
		h.step()
		h.view.kill(2)
		h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 2, 1, 1))
		assert_int(h.state().status).is_equal(DONE if assist else PENDING)
		h.view.set_field(1, "poss", 0)
		h.step()
		h.view.kill(3)
		h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 3, 1, 1))
		assert_int(h.state().status).is_equal(DONE)


# GD-30: a bomb lands after its Dart died; the kill still counts, also for a pilot objective the player flew it in.
func test_destroy_credits_a_shot_that_outlives_its_shooter() -> void:
	for tag: String in ["", "pilot"]:
		var o: Dictionary = {"kind": "DESTROY", "params": {"def": "core"}}
		if not tag.is_empty():
			o["assist"] = tag
		var h: MissionHarness = MissionHarness.make([o])
		h.view.add(1, MissionHarness.DART, 0, 0)
		h.view.set_field(1, "poss", 0)
		h.view.add(2, MissionHarness.CORE, 1, 1)
		h.step()
		h.view.kill(1)
		h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 1, 0, 0))
		h.step()
		h.view.kill(2)
		h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 2, 1, 1))
		assert_int(h.state().status).override_failure_message(tag).is_equal(DONE)


func test_a_release_by_death_is_not_the_players_release() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "RELEASE"}])
	h.view.add(6, MissionHarness.DART, 0, 0)
	h.step(MissionHarness.ev(SimEvent.Kind.RELEASED, 6, 0, 0, Vector3.ZERO, 0.0, PackedByteArray([1])))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.RELEASED, 6, 0, 0, Vector3.ZERO, 0.0, PackedByteArray([0])))
	assert_int(h.state().status).is_equal(DONE)


func test_build_counts_finished_structures_of_the_def_near_the_feature() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "BUILD", "params": {"def": "outpost", "near_feature": "relay_site", "radius_m": 600}}])
	h.step(MissionHarness.ev(SimEvent.Kind.BUILD_DONE, 5, MissionHarness.CORE, 0, Vector3(500.0, 0.0, 0.0)))
	h.step(MissionHarness.ev(SimEvent.Kind.BUILD_DONE, 6, MissionHarness.OUTPOST, 0, Vector3(5000.0, 0.0, 0.0)))
	h.step(MissionHarness.ev(SimEvent.Kind.BUILD_DONE, 7, MissionHarness.OUTPOST, 1, Vector3(500.0, 0.0, 0.0)))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.BUILD_DONE, 8, MissionHarness.OUTPOST, 0, Vector3(700.0, 0.0, 0.0)))
	assert_int(h.state().status).is_equal(DONE)


func test_build_before_deadline_fails_when_late() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "BUILD", "params": {"def": "outpost", "before_s": 1}}])
	h.step([], 29)
	assert_int(h.state().status).is_equal(PENDING)
	h.step([], 2)
	assert_int(h.state().status).is_equal(FAILED)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.LOST)


func test_produce_counts_spawns_of_the_def() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "PRODUCE", "params": {"def": "harvester", "count": 2}}])
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 5, MissionHarness.HARVESTER, 0))
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 6, MissionHarness.DART, 0))
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 7, MissionHarness.HARVESTER, 1))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.SPAWN, 8, MissionHarness.HARVESTER, 0))
	assert_int(h.state().status).is_equal(DONE)


func test_capture_needs_a_relay_capture_alert_for_the_team() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "CAPTURE"}])
	var kind: int = MissionDef.ALERT_NAMES.find("RELAY_CAPTURED")
	h.step(MissionHarness.ev(SimEvent.Kind.ALERT, kind, 3, 1))
	h.step(MissionHarness.ev(SimEvent.Kind.ALERT, MissionDef.ALERT_NAMES.find("RELAY_CONTESTED"), 3, 0))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.ALERT, kind, 3, 0))
	assert_int(h.state().status).is_equal(DONE)


func test_tow_salvage_sums_delivered_ore() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "TOW_SALVAGE", "params": {"amount": 1500}}])
	h.step(MissionHarness.ev(SimEvent.Kind.SALVAGE_DELIVERED, 5, 6, 0, Vector3.ZERO, 900.0))
	h.step(MissionHarness.ev(SimEvent.Kind.SALVAGE_DELIVERED, 5, 6, 1, Vector3.ZERO, 900.0))
	assert_float(h.state().progress).is_equal_approx(0.6, 0.001)
	h.step(MissionHarness.ev(SimEvent.Kind.SALVAGE_DELIVERED, 5, 6, 0, Vector3.ZERO, 600.0))
	assert_int(h.state().status).is_equal(DONE)


func test_possess_and_release_follow_the_players_slot() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "POSSESS", "params": {"def": "dart"}}, {"kind": "RELEASE"}])
	h.view.add(5, MissionHarness.HARVESTER, 0, 0)
	h.view.add(6, MissionHarness.DART, 0, 0)
	h.step(MissionHarness.ev(SimEvent.Kind.POSSESSED, 5, 0, 0))
	h.step(MissionHarness.ev(SimEvent.Kind.POSSESSED, 6, 1, 0))
	h.step(MissionHarness.ev(SimEvent.Kind.RELEASED, 6, 1, 0))
	assert_int(h.state(0).status).is_equal(PENDING)
	assert_int(h.state(1).status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.POSSESSED, 6, 0, 0))
	h.step(MissionHarness.ev(SimEvent.Kind.RELEASED, 6, 0, 0))
	assert_int(h.state(0).status).is_equal(DONE)
	assert_int(h.state(1).status).is_equal(DONE)


func test_dock_in_needs_the_players_ship_to_dock() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "DOCK_IN"}])
	h.view.add(5, MissionHarness.DART, 1, 1)
	h.view.add(6, MissionHarness.DART, 0, 0)
	h.step(MissionHarness.ev(SimEvent.Kind.DOCKED, 5, 9, 1))
	assert_int(h.state().status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.DOCKED, 6, 9, 0))
	assert_int(h.state().status).is_equal(DONE)


func test_no_event_is_a_constraint_that_fails_on_the_named_alert_or_event() -> void:
	var o: Array = [{"kind": "NO_EVENT", "optional": true, "params": {"alert": "TOWER_OFFLINE"}},
			{"kind": "NO_EVENT", "optional": true, "params": {"event": "LOW_POWER"}}, {"kind": "SURVIVE_UNTIL", "params": {"s": 1}}]
	var h: MissionHarness = MissionHarness.make(o)
	h.step(MissionHarness.ev(SimEvent.Kind.ALERT, MissionDef.ALERT_NAMES.find("TOWER_OFFLINE"), 3, 1))   # the enemy's tower
	assert_int(h.state(0).status).is_equal(PENDING)
	h.step(MissionHarness.ev(SimEvent.Kind.ALERT, MissionDef.ALERT_NAMES.find("TOWER_OFFLINE"), 3, 0))
	assert_int(h.state(0).status).is_equal(FAILED)
	h.step(MissionHarness.ev(SimEvent.Kind.LOW_POWER, 0, 0, 0))
	assert_int(h.state(1).status).is_equal(FAILED)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)   # optional: the mission goes on


func test_camera_tier_completes_when_ui_reports_the_tier() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "CAMERA_TIER", "params": {"tier": "commander"}}])
	h.runtime.on_camera_tier(&"chase")
	h.step()
	assert_int(h.state().status).is_equal(PENDING)
	h.runtime.on_camera_tier(&"commander")
	h.runtime.on_camera_tier(&"chase")      # going back does not undo it
	h.step()
	assert_int(h.state().status).is_equal(DONE)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.WON)
