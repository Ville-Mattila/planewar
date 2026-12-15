extends GdUnitTestSuite
## TA-31: the 03 s13 downshift rule: rolling 10 s average frame time > target x 1.25 for 20 s = one step down.


func _b() -> QualityBenchmarkDef:
	return Ai16Kit.content().quality_benchmark


func _run(d: QualityDownshift, frame_s: float, seconds: float) -> float:
	var t: float = 0.0
	while t < seconds:
		if d.feed(frame_s):
			return t + frame_s
		t += frame_s
	return -1.0


func test_healthy_frames_never_trigger() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	assert_float(_run(d, 1.0 / 60.0, 120.0)).is_less(0.0)
	assert_float(d.over_s).is_equal(0.0)


func test_slightly_over_target_but_inside_25_percent_does_not_trigger() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	assert_float(_run(d, 1.2 / 60.0, 120.0)).is_less(0.0)


func test_sustained_overload_triggers_after_the_window_fills_and_20_s() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	var at: float = _run(d, 1.0 / 30.0, 120.0)   # 30 fps against a 60 fps target
	assert_float(at).is_greater_equal(d.sustain_s)
	assert_float(at).is_less(d.sustain_s + 1.0)


func test_target_30_tolerates_30_fps_but_not_20() -> void:
	var ok: QualityDownshift = QualityDownshift.new(30, _b())
	assert_float(_run(ok, 1.0 / 30.0, 90.0)).is_less(0.0)
	var slow: QualityDownshift = QualityDownshift.new(30, _b())
	assert_float(_run(slow, 1.0 / 20.0, 90.0)).is_greater(0.0)


func test_a_recovery_resets_the_sustain_clock() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	assert_float(_run(d, 1.0 / 30.0, 15.0)).is_less(0.0)
	assert_float(d.over_s).is_greater(0.0)
	assert_float(_run(d, 1.0 / 144.0, 12.0)).is_less(0.0)   # average falls below the limit
	assert_float(d.over_s).is_equal(0.0)
	assert_float(_run(d, 1.0 / 30.0, 15.0)).is_less(0.0)    # 15 s again: still not 20 s in a row


func test_a_single_stall_is_clamped() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	var _a: bool = d.feed(30.0)
	assert_float(d.average_s()).is_less_equal(QualityDownshift.MAX_SAMPLE_S)
	assert_float(d.over_s).is_less_equal(QualityDownshift.MAX_SAMPLE_S)


func test_rearm_clears_and_retargets() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	var _r: float = _run(d, 1.0 / 30.0, 10.0)
	d.rearm(30)
	assert_int(d.target_fps).is_equal(30)
	assert_float(d.over_s).is_equal(0.0)
	assert_float(d.average_s()).is_equal(0.0)
	assert_float(d.limit_s()).is_equal_approx(1.25 / 30.0, 0.0001)


func test_rule_values_come_from_the_def() -> void:
	var d: QualityDownshift = QualityDownshift.new(60, _b())
	assert_float(d.window_s).is_equal(10.0)
	assert_float(d.over_factor).is_equal(1.25)
	assert_float(d.sustain_s).is_equal(20.0)
	var quick: QualityDownshift = QualityDownshift.new(60, QualityBenchmarkDef.from_dict({"downshift": {"window_s": 2.0, "over_factor": 1.5, "sustain_s": 3.0}}))
	assert_float(_run(quick, 1.0 / 20.0, 30.0)).is_between(3.0, 4.0)
