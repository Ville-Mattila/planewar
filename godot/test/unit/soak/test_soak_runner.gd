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


func test_a_nan_position_fails_the_run() -> void:
	var r: SoakRunner = _runner("lite", 1800)
	var _a: bool = r.advance(2)
	var st: EntityStore = r.world().store()
	st.hp[st.structures[0]] = NAN
	assert_bool(r.advance(5)).is_false()
	assert_str(r.failure).contains("non-finite entity")
	assert_str("\n".join(r.lines)).contains("SOAK_END ticks=3 ok=0")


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


func _runner(profile: String, ticks: int) -> SoakRunner:
	var c: SoakConfig = SoakConfig.load_file(DIR + profile + ".json")
	assert_str(c.error).is_empty()
	return SoakRunner.new(c, _content(), ticks)


func _content() -> ContentSet:
	if ContentDB.content_set() == null:
		var _r: Result = ContentDB.load_all()
	return ContentDB.content_set()
