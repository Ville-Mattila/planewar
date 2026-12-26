extends GdUnitTestSuite
## TA-32: F3 perf overlay: the frame window, the metrics reader and formatter, the toggle key, the web print rule, and
## the running scene (real engine frames, injected clock) through show, hide, show, a hitch and a paused tree.

const OVERLAY_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"
const FRAME_USEC: int = 125000      ## eight frames make one second
const UNKNOWN_PREFIX: String = "fps -- | frame avg -- / worst -- ms"

var _lines: Array[String] = []
var _now_usec: int = 0


func _collect(line: String) -> void:
	_lines.append(line)


func _clock() -> int:
	return _now_usec


func before_test() -> void:
	_lines.clear()
	_now_usec = 0


func after_test() -> void:
	get_tree().paused = false


## The real scene, mounted, with the test's clock. Returns at the start of a frame, so each `_frame` after it runs the
## overlay's own `_process` exactly once.
func _mount() -> PerfOverlay:
	var packed: PackedScene = load(OVERLAY_SCENE) as PackedScene
	var overlay: PerfOverlay = auto_free(packed.instantiate()) as PerfOverlay
	overlay.clock_usec = Callable(self, "_clock")
	overlay.on_web = true
	overlay.web_sink = Callable(self, "_collect")
	await get_tree().process_frame
	add_child(overlay)
	return overlay


## One engine frame, `ms` of clock time after the previous one.
func _frame(ms: int) -> void:
	_now_usec += ms * 1000
	await get_tree().process_frame


func _frames(count: int, ms: int) -> void:
	for i in count:
		await _frame(ms)


func _shown_text(overlay: PerfOverlay) -> String:
	return (overlay.get_child(0) as Label).text


func _sample() -> Dictionary:
	return {"fps": 60.0, "frame_avg_ms": 16.7, "frame_worst_ms": 41.2, "process_ms": 2.5, "sim_ms": 1.25,
		"draw_calls": 310, "tris": 45000, "static_mb": 128.0, "video_mb": 64.5}


func test_window_reports_average_and_worst_frame_interval() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	assert_bool(w.step(0)).is_false()                           # first frame: no interval yet
	assert_bool(w.step(16000)).is_false()                       # 16.0 ms
	assert_bool(w.step(600000)).is_false()                      # 584.0 ms: the worst, in the middle
	assert_bool(w.step(1000000)).is_true()                      # 400.0 ms closes the 1 s window
	assert_float(w.last_avg_ms).is_equal_approx(1000.0 / 3.0, 0.001)
	assert_float(w.last_worst_ms).is_equal_approx(584.0, 0.001)


func test_window_throttles_until_one_period_of_real_time() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 8:
		assert_bool(w.step(i * FRAME_USEC)).is_false()
	assert_bool(w.step(8 * FRAME_USEC)).is_true()
	assert_int(w.windows_done).is_equal(1)


func test_window_samples_once_per_period() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 25:
		var _closed: bool = w.step(i * FRAME_USEC)
	assert_int(w.windows_done).is_equal(3)


func test_reset_forgets_the_window() -> void:
	var w: PerfOverlayWindow = PerfOverlayWindow.new(1.0)
	for i in 9:
		var _closed: bool = w.step(i * FRAME_USEC)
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


func test_read_reports_unknown_static_memory_when_the_engine_counts_none() -> void:
	assert_float(PerfOverlayMetrics.static_mb(0.0)).is_equal(-1.0)      # release builds: the monitor reads 0
	assert_float(PerfOverlayMetrics.static_mb(2.0 * PerfOverlayMetrics.MB_BYTES)).is_equal(2.0)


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


func test_running_overlay_reads_unknown_after_every_show() -> void:
	var overlay: PerfOverlay = await _mount()
	for showing in 3:
		overlay.toggle()
		assert_str(_shown_text(overlay)).starts_with(UNKNOWN_PREFIX)   # before any frame: nothing stale
		await _frames(10, 100)                                         # baseline + 900 ms
		assert_str(_shown_text(overlay)).starts_with(UNKNOWN_PREFIX)
		await _frame(100)                                              # first full window
		assert_str(_shown_text(overlay)).contains("frame avg 100.0 / worst 100.0 ms")
		assert_str(_shown_text(overlay)).starts_with("fps 10 ")        # APP-05: from its own window, not the engine's
		assert_str(_shown_text(overlay)).not_contains("fps --")
		overlay.toggle()
		await _frames(2, 100)


func test_running_overlay_reports_a_hitch_in_the_middle_of_a_window_as_worst() -> void:
	var overlay: PerfOverlay = await _mount()
	overlay.toggle()
	await _frames(4, 100)           # baseline + 300 ms
	await _frame(400)               # the hitch, mid-window
	await _frames(3, 100)           # closes at 1000 ms: seven intervals
	assert_str(_shown_text(overlay)).contains("frame avg 142.9 / worst 400.0 ms")


func test_running_overlay_never_counts_time_spent_hidden() -> void:
	var overlay: PerfOverlay = await _mount()
	overlay.toggle()
	await _frames(5, 100)           # hidden again in the middle of a window
	overlay.toggle()
	await _frames(3, 5000)
	overlay.toggle()
	await _frame(5000)              # first frame after show: baseline only
	assert_str(_shown_text(overlay)).starts_with(UNKNOWN_PREFIX)
	await _frames(10, 100)
	assert_str(_shown_text(overlay)).contains("frame avg 100.0 / worst 100.0 ms")


func test_running_overlay_keeps_sampling_while_the_tree_is_paused() -> void:
	var overlay: PerfOverlay = await _mount()
	get_tree().paused = true
	var press: InputEventKey = InputEventKey.new()
	press.keycode = KEY_F3
	press.pressed = true
	get_viewport().push_input(press)
	assert_bool(overlay.visible).is_true()      # F3 still reaches it
	await _frames(11, 100)
	get_tree().paused = false
	assert_str(_shown_text(overlay)).contains("frame avg 100.0 / worst 100.0 ms")


func test_scene_samples_only_while_visible_and_prints_only_on_web_when_shown() -> void:
	var overlay: PerfOverlay = await _mount()
	assert_bool(overlay.visible).is_false()
	await _frames(4, 500)                       # hidden: nothing measured or printed
	assert_str(overlay.last_line).is_empty()
	assert_int(_lines.size()).is_equal(0)
	overlay.toggle()
	await _frames(3, 400)                       # baseline + 800 ms: not a period
	assert_int(_lines.size()).is_equal(0)       # the "--" line on show is not printed
	await _frame(400)                           # 1.2 s: one periodic sample
	assert_int(_lines.size()).is_equal(1)
	overlay.toggle()
	await _frames(2, 1500)
	assert_int(_lines.size()).is_equal(1)       # hidden again: no further line
	overlay.console_on_web = false
	overlay.toggle()
	await _frames(3, 1500)
	assert_int(_lines.size()).is_equal(1)       # opt-out honoured while shown
