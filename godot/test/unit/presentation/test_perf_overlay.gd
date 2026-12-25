extends GdUnitTestSuite
## TA-32: F3 perf overlay: the metrics reader and formatter, the toggle key, the web console line, and the mounted scene.

const OVERLAY_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"


func _sample() -> Dictionary:
	return {"fps": 60.0, "frame_ms": 16.5, "sim_ms": 1.25, "draw_calls": 310, "tris": 45000,
		"static_mb": 128.0, "video_mb": 64.5}


func test_read_returns_every_monitor_field() -> void:
	var m: Dictionary = PerfOverlayMetrics.read()
	for key: String in ["fps", "frame_ms", "sim_ms", "draw_calls", "tris", "static_mb", "video_mb"]:
		assert_bool(m.has(key)).is_true()
		assert_float(float(m[key])).is_greater_equal(0.0)


func test_format_line_shows_frame_sim_draw_tri_and_mem() -> void:
	var line: String = PerfOverlayMetrics.format_line(_sample())
	assert_str(line).is_equal("fps 60 | frame 16.50 ms | sim 1.25 ms | draw 310 | tri 45000 | mem 128.0 MB static, 64.5 MB video")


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


func test_scene_starts_hidden_and_toggles_with_sample() -> void:
	var packed: PackedScene = load(OVERLAY_SCENE) as PackedScene
	assert_object(packed).is_not_null()
	var overlay: PerfOverlay = auto_free(packed.instantiate()) as PerfOverlay
	add_child(overlay)
	assert_bool(overlay.visible).is_false()
	overlay.toggle()
	assert_bool(overlay.visible).is_true()
	assert_str(overlay.sample_now()).contains("draw")
	assert_str(overlay.last_line).contains("tri")
	overlay.toggle()
	assert_bool(overlay.visible).is_false()
