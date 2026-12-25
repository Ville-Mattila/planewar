extends GdUnitTestSuite
## TA-32: F3 perf overlay: the frame window (throttle, periodic sample, avg / worst), the metrics reader and formatter,
## the toggle key, the web print rule, and the mounted scene sampling only while visible.

const OVERLAY_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"
const FRAME_S: float = 0.125        ## exact in binary: eight frames make one second

var _lines: Array[String] = []


func _collect(line: String) -> void:
	_lines.append(line)


func _sample() -> Dictionary:
	return {"fps": 60.0, "frame_avg_ms": 16.7, "frame_worst_ms": 41.2, "process_ms": 2.5, "sim_ms": 1.25,
		"draw_calls": 310, "tris": 45000, "static_mb": 128.0, "video_mb": 64.5}


func test_window_reports_average_and_worst_frame_interval() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	assert_bool(w.step(0, 0.0)).is_false()                      # first frame: no interval yet
	assert_bool(w.step(16000, 0.5)).is_false()                  # 16.0 ms
	assert_bool(w.step(16000 + 41200, 0.5)).is_true()           # 41.2 ms closes the 1 s window
	assert_float(w.last_avg_ms).is_equal_approx((16.0 + 41.2) / 2.0, 0.001)
	assert_float(w.last_worst_ms).is_equal_approx(41.2, 0.001)


func test_window_throttles_until_one_period() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 7:
		assert_bool(w.step(i * 125000, FRAME_S)).is_false()
	assert_bool(w.step(7 * 125000, FRAME_S)).is_true()
	assert_int(w.windows_done).is_equal(1)


func test_window_samples_once_per_period() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 24:
		var _closed: bool = w.step(i * 125000, FRAME_S)
	assert_int(w.windows_done).is_equal(3)


func test_reset_forgets_the_window() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 9:
		var _closed: bool = w.step(i * 125000, FRAME_S)
	w.reset()
	assert_int(w.windows_done).is_equal(0)
	assert_float(w.last_avg_ms).is_equal(-1.0)


func test_fps_and_frame_are_unknown_before_the_first_window() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	var m: Dictionary = PerfOverlayMetrics.read(w)
	assert_float(float(m["fps"])).is_equal(-1.0)
	assert_str(PerfOverlayMetrics.format_line(m)).starts_with("fps -- | frame avg -- / worst -- ms")


func test_format_line_shows_frame_avg_worst_process_sim_draw_tri_and_mem() -> void:
	var line: String = PerfOverlayMetrics.format_line(_sample())
	assert_str(line).is_equal("fps 60 | frame avg 16.7 / worst 41.2 ms | process 2.50 ms | sim worst 1.25 ms | draw 310 | tri 45000 | mem 128.0 MB static, 64.5 MB video")


func test_zero_static_memory_shows_na() -> void:
	var m: Dictionary = _sample()
	m["static_mb"] = -1.0
	assert_str(PerfOverlayMetrics.format_line(m)).contains("mem n/a static")
	assert_str(PerfOverlayMetrics.mb_text(-1.0)).is_equal("n/a")


func test_console_line_carries_the_prefix() -> void:
	assert_str(PerfOverlayMetrics.console_line(_sample())).starts_with(PerfOverlayMetrics.LINE_PREFIX + "fps 60")


func test_only_f3_press_toggles() -> void:
	var press: InputEventKey = InputEventKey.new()
	press.keycode = KEY_F3
	press.pressed = true
	assert_bool(PerfOverlay.is_toggle_event(press)).is_true()
	var echo: InputEventKey = press.duplicate() as InputEventKey
	echo.echo = true
	assert_bool(PerfOverlay.is_toggle_event(echo)).is_false()
	var release: InputEventKey = press.duplicate() as InputEventKey
	release.pressed = false
	assert_bool(PerfOverlay.is_toggle_event(release)).is_false()
	var other: InputEventKey = press.duplicate() as InputEventKey
	other.keycode = KEY_F4
	assert_bool(PerfOverlay.is_toggle_event(other)).is_false()


func test_web_print_only_when_web_shown_and_opted_in() -> void:
	assert_bool(PerfOverlay.web_print_due(true, true, true)).is_true()
	assert_bool(PerfOverlay.web_print_due(true, false, true)).is_false()   # hidden: no line in normal play
	assert_bool(PerfOverlay.web_print_due(true, true, false)).is_false()   # opt-out
	assert_bool(PerfOverlay.web_print_due(false, true, true)).is_false()   # desktop


func test_scene_samples_only_while_visible_and_prints_only_on_web_when_shown() -> void:
	var packed: PackedScene = load(OVERLAY_SCENE) as PackedScene
	assert_object(packed).is_not_null()
	var overlay: PerfOverlay = auto_free(packed.instantiate()) as PerfOverlay
	add_child(overlay)
	overlay.set_process(false)          # the test drives _process itself
	overlay.on_web = true
	overlay.web_sink = Callable(self, "_collect")
	assert_bool(overlay.visible).is_false()
	for i in 4:
		overlay._process(0.5)           # hidden: nothing measured or printed
	assert_str(overlay.last_line).is_empty()
	assert_int(_lines.size()).is_equal(0)
	overlay.toggle()
	overlay._process(0.4)
	overlay._process(0.4)
	assert_int(_lines.size()).is_equal(0)   # throttled: 0.8 s is not a period
	overlay._process(0.4)                    # 1.2 s: one periodic sample
	assert_int(_lines.size()).is_equal(1)
	assert_str(overlay.last_line).contains("frame avg")
	overlay.toggle()
	overlay._process(1.5)
	assert_int(_lines.size()).is_equal(1)   # hidden again: no further line
	overlay.toggle()
	overlay.console_on_web = false
	overlay._process(1.5)
	assert_int(_lines.size()).is_equal(1)   # opt-out honoured while shown
