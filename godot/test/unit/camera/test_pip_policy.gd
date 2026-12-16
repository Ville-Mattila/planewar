extends GdUnitTestSuite
## UX-15 PipPolicy (06 s5.6): HIGH renders a 320x180 SubViewport every 3rd frame, MEDIUM 256x144 at 10 fps, LOW and web-mobile
## draw the 2D schematic at 4 Hz; any tier falls back after 3 s of missed frames or draw calls over budget; the settings
## force it. The fallbacks latch.


func _p(tier: StringName, mobile: bool = false, web_mobile: bool = false) -> PipPolicy:
	var p: PipPolicy = PipPolicy.new()
	p.configure(CameraTuning.load_file(), tier, mobile, web_mobile)
	return p


func test_tier_table_comes_from_camera_json() -> void:
	var h: PipPolicy = _p(&"high")
	assert_int(h.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	assert_vector(h.px).is_equal(Vector2i(320, 180))
	assert_int(h.every_frames).is_equal(3)
	assert_float(h.lod_bias).is_equal(2.0)
	var m: PipPolicy = _p(&"medium")
	assert_int(m.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	assert_vector(m.px).is_equal(Vector2i(256, 144))
	assert_float(m.render_hz).is_equal(10.0)
	var l: PipPolicy = _p(&"low")
	assert_int(l.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_int(l.why()).is_equal(PipPolicy.Why.TIER)
	assert_float(l.schematic_hz).is_equal(4.0)
	assert_int(_p(&"nonsense").mode()).is_equal(PipPolicy.Mode.SCHEMATIC)   # unknown = the safe side


func test_draw_call_budgets_are_150_pc_and_60_mobile() -> void:
	assert_int(_p(&"high").budget()).is_equal(150)
	assert_int(_p(&"high", true).budget()).is_equal(60)
	assert_int(_p(&"medium", false, true).budget()).is_equal(60)


func test_web_mobile_is_always_2d() -> void:
	var p: PipPolicy = _p(&"high", false, true)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_int(p.why()).is_equal(PipPolicy.Why.WEB_MOBILE)


func test_high_renders_every_third_frame() -> void:
	var p: PipPolicy = _p(&"high")
	var due: Array[bool] = []
	for i: int in 9:
		due.append(p.render_due(1.0 / 60.0))
	assert_array(due).is_equal([false, false, true, false, false, true, false, false, true])
	assert_bool(p.schematic_due(1.0)).is_false()


func test_medium_renders_at_10_fps() -> void:
	var p: PipPolicy = _p(&"medium")
	var n: int = 0
	for i: int in 600:   # 10 s at 60 fps
		if p.render_due(1.0 / 60.0):
			n += 1
	assert_int(n).is_between(99, 101)


func test_schematic_refreshes_at_4_hz() -> void:
	var p: PipPolicy = _p(&"low")
	var n: int = 0
	for i: int in 600:
		if p.schematic_due(1.0 / 60.0):
			n += 1
		assert_bool(p.render_due(1.0 / 60.0)).is_false()
	assert_int(n).is_between(39, 41)


func test_three_seconds_of_missed_frames_fall_back_and_latch() -> void:
	var p: PipPolicy = _p(&"high")
	for i: int in 49:   # 2.94 s of 60 ms frames: each over 1.25 / 60 s
		p.feed_frame(0.06, 60)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	for i: int in 3:
		p.feed_frame(0.06, 60)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_int(p.why()).is_equal(PipPolicy.Why.SLOW_MAIN)
	for i: int in 600:
		p.feed_frame(0.001, 60)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)   # never back up during the match


func test_a_good_frame_resets_the_slow_clock() -> void:
	var p: PipPolicy = _p(&"high")
	for i: int in 300:
		p.feed_frame(0.06, 60)
		if i % 40 == 39:
			p.feed_frame(1.0 / 60.0, 60)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)


func test_frame_target_follows_the_tier() -> void:
	var p: PipPolicy = _p(&"high")
	for i: int in 200:   # 30 fps frames are fine against a 30 fps target and slow against 60
		p.feed_frame(1.0 / 30.0, 30)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	for i: int in 200:
		p.feed_frame(1.0 / 30.0, 60)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)


func test_draw_calls_over_budget_for_30_frames_fall_back() -> void:
	var p: PipPolicy = _p(&"high")
	for i: int in 100:
		p.feed_draw_calls(150)   # at the budget is fine
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	for i: int in 29:
		p.feed_draw_calls(151)
	p.feed_draw_calls(10)        # a good frame resets the run
	for i: int in 29:
		p.feed_draw_calls(151)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)
	p.feed_draw_calls(151)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_int(p.why()).is_equal(PipPolicy.Why.OVER_BUDGET)


func test_mobile_budget_is_tighter() -> void:
	var p: PipPolicy = _p(&"high", true)
	for i: int in 30:
		p.feed_draw_calls(61)
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)


func test_pip_2d_setting_forces_the_schematic() -> void:
	var p: PipPolicy = _p(&"high")
	p.force_2d = true
	assert_int(p.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_int(p.why()).is_equal(PipPolicy.Why.SETTING)
	p.force_2d = false
	assert_int(p.mode()).is_equal(PipPolicy.Mode.RENDER_3D)


func test_panel_size_by_profile() -> void:
	var p: PipPolicy = _p(&"high")
	assert_vector(p.panel_du(true)).is_equal(Vector2(160.0, 90.0))
	assert_vector(p.panel_du(false)).is_equal(Vector2(320.0, 180.0))
