extends GdUnitTestSuite
## GD-29: each fail kind, and MissionRuntime's own rules (result, triggers, assists, load errors).

const FAILED: int = ObjectiveState.Status.FAILED
const LOST: int = MissionRuntime.Result.LOST
const SURVIVE: Dictionary = {"kind": "SURVIVE_UNTIL", "params": {"s": 600}}


func test_core_lost_by_event_or_by_player_state() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "CORE_LOST"}])
	h.step(MissionHarness.ev(SimEvent.Kind.PLAYER_ELIMINATED, 1, 0, 1))
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.step(MissionHarness.ev(SimEvent.Kind.PLAYER_ELIMINATED, 0, 1, 0))
	assert_int(h.runtime.result()).is_equal(LOST)
	assert_str(String(h.runtime.lost_by())).is_equal("CORE_LOST")
	var s: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "CORE_LOST"}])
	s.view.eliminated[0] = true
	s.step()
	assert_int(s.runtime.result()).is_equal(LOST)


func test_ally_core_lost_ignores_the_players_own_core_and_enemies() -> void:
	var extra: Dictionary = {"teams": [[0, 2], [1]]}
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "ALLY_CORE_LOST"}], extra)
	h.view.add(1, MissionHarness.DART, 0, 0)
	h.step(MissionHarness.ev(SimEvent.Kind.PLAYER_ELIMINATED, 1, 0, 1))
	h.step(MissionHarness.ev(SimEvent.Kind.PLAYER_ELIMINATED, 0, 0, 0))
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.step(MissionHarness.ev(SimEvent.Kind.PLAYER_ELIMINATED, 2, 0, 0))
	assert_int(h.runtime.result()).is_equal(LOST)


func test_entity_lost_counts_team_deaths_of_the_def() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "ENTITY_LOST", "params": {"def": "harvester", "count": 2}}])
	for i: int in 3:
		h.view.add(10 + i, MissionHarness.HARVESTER, 0, 0)
	h.view.add(20, MissionHarness.HARVESTER, 1, 1)
	h.view.add(21, MissionHarness.DART, 0, 0)
	h.step()
	h.view.kill(20)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 20, 0, 1))        # an enemy Harvester
	h.view.kill(21)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 21, 0, 0))        # our Dart
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.view.kill(10)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 10, 20, 0))
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.view.kill(11)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, 11, 20, 0))
	assert_int(h.runtime.result()).is_equal(LOST)


func test_enemy_delivers_counts_distinct_unloading_enemy_haulers() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "ENEMY_DELIVERS", "params": {"def": "harvester", "count": 2}}])
	for i: int in 3:
		h.view.add(30 + i, MissionHarness.HARVESTER, 1, 1)
		h.view.set_field(30 + i, "cargo", 80.0)
	h.view.add(40, MissionHarness.HARVESTER, 0, 0)
	h.view.set_field(40, "cargo", 80.0)
	h.step()
	h.view.set_field(40, "cargo", 0.0)         # ours: ignored
	h.view.set_field(30, "cargo", 0.0)
	h.step()
	h.view.kill(31)                             # killed loaded: not a delivery
	h.step()
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.view.set_field(32, "cargo", 0.0)
	h.step()
	assert_int(h.runtime.result()).is_equal(LOST)


func test_enemy_delivers_never_counts_a_structure_emptying_its_buffer() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "ENEMY_DELIVERS", "params": {"def": "ice_extractor", "count": 1}}])
	h.view.add(50, MissionHarness.EXTRACTOR, 1, 1)
	h.view.set_field(50, "cargo", 80.0)
	h.step()
	h.view.set_field(50, "cargo", 0.0)          # a Hauler took the buffer
	h.step()
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)


func test_power_below_needs_a_run_of_seconds_after_the_start_time() -> void:
	var f: Dictionary = {"kind": "POWER_BELOW", "params": {"ratio": 0.5, "seconds": 1, "after_s": 1}}
	var h: MissionHarness = MissionHarness.make([SURVIVE], [f])
	h.view.stock[0] = Vector3(0.0, 0.0, 0.1)
	h.step([], 30)                              # before after_s: ignored
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.step([], 20)
	h.view.stock[0] = Vector3(0.0, 0.0, 0.9)    # recovery resets the run
	h.step()
	h.view.stock[0] = Vector3(0.0, 0.0, 0.1)
	h.step([], 29)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.step([], 2)
	assert_int(h.runtime.result()).is_equal(LOST)


func test_time_up_loses_at_the_time() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE], [{"kind": "TIME_UP", "params": {"s": 2}}])
	h.run_to(1.9)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.RUNNING)
	h.run_to(2.0)
	assert_int(h.runtime.result()).is_equal(LOST)
	assert_str(String(h.runtime.lost_by())).is_equal("TIME_UP")


func test_a_fail_beats_a_win_on_the_same_tick() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "SURVIVE_UNTIL", "params": {"s": 1}}], [{"kind": "TIME_UP", "params": {"s": 1}}])
	h.run_to(1.0)
	assert_int(h.runtime.result()).is_equal(LOST)


func test_result_latches_and_stops_evaluating() -> void:
	var h: MissionHarness = MissionHarness.make([{"kind": "SURVIVE_UNTIL", "params": {"s": 1}}])
	h.run_to(1.0)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.WON)
	var t: float = h.runtime.elapsed_s()
	h.step([], 5)
	assert_float(h.runtime.elapsed_s()).is_equal(t)


func test_triggers_fire_once_in_time_order() -> void:
	var trig: Array = [{"at_s": 1, "do": "DIALOGUE", "key": "campaign_m_test.one"}, {"at_s": 2, "do": "DIALOGUE", "key": "campaign_m_test.two"}]
	var h: MissionHarness = MissionHarness.make([SURVIVE], [], {"triggers": trig})
	h.run_to(1.0)
	assert_array(Array(h.runtime.take_dialogue())).contains_exactly(["campaign_m_test.one"])
	h.run_to(2.5)
	assert_array(Array(h.runtime.take_dialogue())).contains_exactly(["campaign_m_test.two"])
	assert_array(Array(h.runtime.take_dialogue())).is_empty()


func test_economy_assist_turns_the_adjutant_on_once() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE])
	h.runtime.set_assists(PackedStringArray(["economy", "bogus"]))
	h.step([], 3)
	assert_bool(h.runtime.assist_used()).is_true()
	assert_int(h.sink.submitted.size()).is_equal(1)
	var c: Command = h.sink.submitted[0]
	assert_int(c.kind).is_equal(Command.Kind.SET_ADJUTANT)
	assert_int(c.player).is_equal(0)
	assert_int(c.payload[0]).is_equal(1)


func test_no_assist_means_no_command_and_no_cap() -> void:
	var h: MissionHarness = MissionHarness.make([SURVIVE])
	h.step([], 3)
	assert_int(h.sink.submitted.size()).is_equal(0)
	assert_bool(h.runtime.assist_used()).is_false()
	var no_offer: MissionHarness = MissionHarness.make([SURVIVE], [], {"assist_options": []})
	no_offer.runtime.set_assists(PackedStringArray(["economy"]))
	assert_bool(no_offer.runtime.assist_used()).is_false()


func test_objective_states_expose_id_kind_flags() -> void:
	var o: Array = [{"id": "a", "kind": "SURVIVE_UNTIL", "params": {"s": 9}, "assist": "economy"},
			{"id": "b", "kind": "SURVIVE_UNTIL", "params": {"s": 9}, "optional": true}]
	var h: MissionHarness = MissionHarness.make(o)
	var s: Array[ObjectiveState] = h.runtime.objective_states()
	assert_int(s.size()).is_equal(2)
	assert_str(String(s[0].id)).is_equal("a")
	assert_str(String(s[0].assist)).is_equal("economy")
	assert_bool(s[1].optional).is_true()


func test_a_tripped_optional_does_not_lose_and_pending_optional_does_not_block() -> void:
	var o: Array = [SURVIVE.duplicate(), {"kind": "STOCKPILE", "optional": true, "params": {"resource": "ore", "amount": 99999}}]
	var h: MissionHarness = MissionHarness.make(o)
	h.run_to(600.0)
	assert_int(h.runtime.result()).is_equal(MissionRuntime.Result.WON)
	assert_int(h.state(1).status).is_not_equal(FAILED)
