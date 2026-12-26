extends GdUnitTestSuite
## TA-34: the soak runner and its checks. A short real run (lite) plus one negative case per check.
## timing: runaway guards only (R0 B.17 A-97)

const DIR: String = "res://test/soak/configs/"


func test_a_short_lite_run_passes_and_reports() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	while r.advance(600):
		pass
	assert_str(r.failure).is_empty()
	assert_int(r.sim_ticks).is_equal(1800)
	assert_str(String(r.match_rows[0]["caps_profile"])).is_equal("lite")
	assert_bool(r.match_rows[0]["ended"]).is_false()
	var text: String = "\n".join(r.lines)
	assert_str(text).contains("SOAK_MINUTE 1 ")
	assert_str(text).contains("\"type\":\"run\"")
	assert_str(text).contains("SOAK_END ticks=1800 ok=1")
	assert_int(r.monitor.peak_structures).is_greater(0)
	assert_int(r.monitor.peak_player_units).is_greater(0)
	assert_str(text).contains("\"cap_reached\"")
	var row: Dictionary = r.match_rows[0]
	for key: String in ["ts", "sha", "runner", "seed"]:
		assert_bool(row.has(key)).is_true()
	assert_str(str(row["ts"])).ends_with("+00:00")


func test_a_nan_position_is_found() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	var _a: bool = r.advance(2)
	var w: SimWorld = r.world()
	var st: EntityStore = w.store()
	assert_str(r.monitor.non_finite(w)).is_empty()
	# Not stepped on: the sim indexes out of bounds on a NaN position (spatial.gd), which gdUnit counts as an error.
	st.pos[st.ground[0]] = Vector3(NAN, 0.0, 0.0)
	assert_str(r.monitor.non_finite(w)).contains("non-finite entity slot %d " % st.ground[0])


func test_a_non_finite_value_fails_the_run() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	var _a: bool = r.advance(2)
	var st: EntityStore = r.world().store()
	st.hp[st.structures[0]] = NAN
	assert_bool(r.advance(5)).is_false()
	assert_str(r.failure).contains("non-finite entity")
	var text: String = "\n".join(r.lines)
	assert_str(text).contains("SOAK_FAIL config=lite match=1 seed=3403: non-finite")
	assert_str(text).contains("SOAK_END ticks=3 ok=0")
	assert_bool(r.match_rows[0]["ok"]).is_false()
	assert_str(str(r.match_rows[0]["fail"])).contains("non-finite entity")


func test_a_frozen_sim_tick_fails_the_run() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	var _a: bool = r.advance(2)
	r.session().phase = Protocol.SessionPhase.LOBBY   # the world steps only while PLAYING
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).contains("the sim tick did not advance past 2")


func test_an_unknown_caps_profile_or_difficulty_fails_at_the_start() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	r.config.caps_profile = &"litee"
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).is_equal("unknown caps profile 'litee'")
	assert_str(str(r.match_rows[0]["fail"])).is_equal(r.failure)
	r = _runner("lite", 1800)
	r.config.difficulty = &"nrmal"
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).is_equal("unknown difficulty 'nrmal'")
	assert_int(r.sim_ticks).is_equal(0)


func test_an_ai_hook_removed_at_two_minutes_fails_the_next_minute() -> void:
	var r: SoakRunner = _runner("lite", 9000)
	var _a: bool = r.advance(3600)
	assert_str(r.failure).is_empty()
	r.world().set_ai_hook(null)
	while r.advance(600):
		pass
	assert_str(r.failure).contains("no AI: bot slot(s) [0, 2, 4, 6] did not think in sim-minute 3")


func test_a_match_ending_on_or_around_a_minute_boundary_is_no_stall(end_tick: int, test_parameters: Array = [
		[1800], [1795], [1805]]) -> void:
	var r: SoakRunner = _runner("lite", 3600)
	var _a: bool = r.advance(1)
	r.world()._rules.hard_end_s = float(end_tick) / 30.0   # the judge ends the match itself at this tick
	while r.advance(600):
		pass
	assert_str(r.failure).is_empty()
	assert_int(r.sim_ticks).is_equal(3600)
	assert_int(r.match_rows.size()).is_equal(2)
	assert_bool(r.match_rows[0]["ended"]).is_true()
	assert_int(r.match_rows[0]["ticks"]).is_equal(end_tick)
	assert_int(r.match_rows[1]["seed"]).is_equal(r.config.seed_value + 1)


func test_a_run_that_must_end_fails_without_a_match_end() -> void:
	var r: SoakRunner = _runner("soak_a", 0)
	r.config.minutes = 0
	r = SoakRunner.new(r.config, _content(), 0)
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).contains("no match end within 0 sim-minutes")


func test_a_tick_over_the_stall_limit_fails_the_run() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	r.config.stall_tick_ms = 0
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).contains("stall: tick")


func test_a_minute_without_movement_fails_the_run() -> void:
	var r: SoakRunner = _runner("lite", 3600)
	r.monitor.min_moved_m = INF
	while r.advance(600):
		pass
	assert_str(r.failure).contains("no unit moved during sim-minute 1")
	assert_int(r.sim_ticks).is_equal(1800)


func test_percentile_is_nearest_rank() -> void:
	var v: PackedInt32Array = PackedInt32Array([50, 10, 40, 20, 30])
	assert_int(SoakMonitor.percentile(v, 0.5)).is_equal(30)
	assert_int(SoakMonitor.percentile(v, 0.95)).is_equal(50)
	assert_int(SoakMonitor.percentile(PackedInt32Array(), 0.95)).is_equal(0)
	assert_int(v[0]).is_equal(50)


# TA-34 append: every branch of SoakRunner._not_as_configured.
func test_a_world_that_is_not_the_configured_match_is_named() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	var _a: bool = r.advance(1)
	var w: SimWorld = r.world()
	assert_str(r._not_as_configured(w)).is_empty()
	var lite: CapsDef = r._caps
	r._caps = _content().match_rules.caps.get(&"standard")
	assert_str(r._not_as_configured(w)).contains("world caps [30, 30, 600, 60]")
	assert_str(r._not_as_configured(w)).contains("are not profile 'lite' [80, 60, 2000, 200]")
	r._caps = lite
	var bots: PackedInt32Array = r.session().bot_slot.duplicate()
	var extra: bool = r.session().bot_slot.push_back(7)
	assert_bool(extra).is_false()
	assert_str(r._not_as_configured(w)).is_equal("5 bots registered, 4 configured")
	r.session().bot_slot = bots.slice(0, 3)
	assert_str(r._not_as_configured(w)).is_equal("bot of slot 6 is not registered")
	r.session().bot_slot = bots
	var _b: bool = r.config.slots.push_back(1)
	assert_str(r._not_as_configured(w)).is_equal("5 slots, profile 'lite' allows 4")


func test_a_balance_config_plays_its_matches_on_cycling_maps_and_seeds() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_b.json")
	c.matches = 2
	var r: SoakRunner = SoakRunner.new(c, _content(), 60)
	r.first_match = 1
	while r.advance(60):
		pass
	assert_str(r.failure).is_empty()
	assert_int(r.match_rows.size()).is_equal(2)
	assert_str(str(r.match_rows[0]["map"])).is_equal("anvil")
	assert_str(str(r.match_rows[1]["map"])).is_equal("rimewater")
	assert_int(r.match_rows[0]["seed"]).is_equal(c.seed_value + 1)
	assert_int(r.match_rows[1]["seed"]).is_equal(c.seed_value + 2)
	assert_int(r.match_rows[0]["match"]).is_equal(2)   # run-wide numbers, not the shard's
	assert_int(r.match_rows[1]["match"]).is_equal(3)
	var text: String = "\n".join(r.lines)
	assert_str(text).contains("\"matches_planned\":2")
	var last: String = r.lines[r.lines.size() - 2]
	var run_row: Dictionary = JSON.parse_string(last.trim_prefix("SOAK_ROW "))
	assert_str(str(run_row["type"])).is_equal("run")
	assert_int(floori(run_row["seed"])).is_equal(c.seed_value + 1)
	assert_int(floori(run_row["match"])).is_equal(2)
	assert_str(text).contains("\"probe_us\"")


func test_bots_silenced_at_commands_until_are_not_a_stall() -> void:
	var c: SoakConfig = SoakConfig.load_file(DIR + "soak_f.json")
	c.matches = 1
	c.commands_until_s = 30
	var r: SoakRunner = SoakRunner.new(c, _content(), 3600)
	while r.advance(600):
		pass
	assert_str(r.failure).is_empty()
	assert_int(r.sim_ticks).is_equal(3600)


func _runner(profile: String, ticks: int) -> SoakRunner:
	var c: SoakConfig = SoakConfig.load_file(DIR + profile + ".json")
	assert_str(c.error).is_empty()
	return SoakRunner.new(c, _content(), ticks)


func _content() -> ContentSet:
	if ContentDB.content_set() == null:
		var _r: Result = ContentDB.load_all()
	return ContentDB.content_set()
