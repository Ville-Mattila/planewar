extends GdUnitTestSuite
## TA-31: the 2 s benchmark: ends within 2 s, builds the depth-5 chunks, p90 verdict, hostile cases.


func _bench() -> QualityBenchmark:
	var b: QualityBenchmark = auto_free(QualityBenchmark.new()) as QualityBenchmark
	b.cfg = Ai16Kit.content().quality_benchmark
	add_child(b)
	return b


func _drive(b: QualityBenchmark, dt: float) -> int:
	var n: int = 0
	while b.is_running() and n < 10000:
		b.step(dt)
		n += 1
	return n


func test_finishes_inside_two_seconds_at_60_fps() -> void:
	var b: QualityBenchmark = _bench()
	b.begin(Terrain.new(), false)
	var frames: int = _drive(b, 1.0 / 60.0)
	assert_bool(b.is_running()).is_false()
	assert_float(b.elapsed_s).is_less_equal(b.cfg.duration_s)
	assert_int(frames).is_greater(100)
	assert_float(b.result_p90_ms).is_greater_equal(0.0)


func test_real_work_runs_and_is_timed_on_a_loaded_map() -> void:
	var t: Terrain = Terrain.new()
	assert_int(t.load_map("res://content/maps/tiny_test")).is_equal(OK)
	var b: QualityBenchmark = _bench()
	b.begin(t, false)
	_drive(b, 1.0 / 60.0)
	assert_int(b.samples.size()).is_greater(100)
	assert_float(b.result_p90_ms).is_greater(0.0)
	assert_float(b.result_p90_ms).is_less(500.0)


func test_stubbed_work_decides_the_p90() -> void:
	var b: QualityBenchmark = _bench()
	b.work_override = func() -> float: return 15.0
	b.begin(Terrain.new(), false)
	_drive(b, 1.0 / 60.0)
	assert_float(b.result_p90_ms).is_equal_approx(15.0, 0.001)


func test_warmup_hitches_are_dropped() -> void:
	var b: QualityBenchmark = _bench()
	var calls: Array[int] = [0]
	b.work_override = func() -> float:
		calls[0] += 1
		return 500.0 if calls[0] <= b.cfg.warmup_frames else 4.0
	b.begin(Terrain.new(), false)
	_drive(b, 1.0 / 60.0)
	assert_float(b.result_p90_ms).is_equal_approx(4.0, 0.001)


func test_a_device_too_slow_for_one_sample_reads_as_low() -> void:
	var b: QualityBenchmark = _bench()
	b.begin(Terrain.new(), false)
	_drive(b, 2.5)   # the first frame already overshoots the window
	assert_bool(b.result_p90_ms == INF).is_true()


func test_finished_signal_carries_the_verdict() -> void:
	var b: QualityBenchmark = _bench()
	var got: Array[float] = []
	var _c: int = b.finished.connect(func(p90: float, _n: int) -> void: got.append(p90))
	b.work_override = func() -> float: return 9.0
	b.begin(Terrain.new(), false)
	_drive(b, 1.0 / 30.0)
	assert_int(got.size()).is_equal(1)
	assert_float(got[0]).is_equal_approx(9.0, 0.001)


func test_viewport_variant_runs_headless() -> void:
	var b: QualityBenchmark = _bench()
	b.begin(Terrain.new(), true)
	_drive(b, 1.0 / 60.0)
	assert_bool(b.is_running()).is_false()
	assert_int(b.get_child_count()).is_equal(1)   # the SubViewport, freed at the end of the frame
	assert_bool(b.get_child(0).is_queued_for_deletion()).is_true()
