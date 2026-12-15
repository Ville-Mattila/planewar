extends GdUnitTestSuite
## APP-01: BootFlow: state order, pre-warm spawns every vfx_prewarm entry, route hand-off, the settings hook (TA-31
## acceptance: apply_prefs only when the quality setting changes), web start gate and WebGL2 error.

const PATH: String = "user://test_boot_flow.cfg"

var _window: Node
var _flow: BootFlow
var _seen: Array[StringName] = []
var _next: StringName = &""
var _next_args: Dictionary = {}
var _failed: StringName = &""


func before_test() -> void:
	_window = auto_free(Node.new()) as Node
	add_child(_window)
	_flow = auto_free(BootFlow.new()) as BootFlow
	add_child(_flow)
	_flow.prefs = BootPrefs.new(PATH)
	_flow.benchmark_enabled = false
	_flow.probe = QualityProbe.new()
	_flow.probe.adapter_name = "test adapter"
	_seen = []
	_next = &""
	_next_args = {}
	_failed = &""
	var _a: int = _flow.progress.connect(func(s: StringName, f: float) -> void:
		if f >= 1.0:
			_seen.append(s))
	var _b: int = _flow.finished.connect(func(n: StringName, a: Dictionary) -> void: _next = n; _next_args = a)
	var _c: int = _flow.failed.connect(func(s: StringName) -> void: _failed = s)


func after_test() -> void:
	Saves.simulate_unavailable = false
	var _e: Error = DirAccess.remove_absolute(PATH)


func test_first_run_runs_every_state_then_hands_off_to_the_age_prompt() -> void:
	await _flow.run(_window)
	assert_array(_seen).is_equal([BootFlow.LOADING_CORE, BootFlow.LOADING_MAP_PACK, BootFlow.PREWARM])
	assert_bool(ContentDB.is_loaded()).is_true()
	assert_that(_next).is_equal(ScreenId.AGE_GATE)
	assert_that(_failed).is_equal(&"")


func test_later_run_goes_to_the_menu_with_footer_args() -> void:
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	await _flow.run(_window)
	assert_that(_next).is_equal(ScreenId.MAIN_MENU)
	assert_str(str(_next_args["content_hash"])).is_equal(ContentDB.content_hash_hex().left(8))
	assert_bool(bool(_next_args["native"])).is_true()
	assert_bool(bool(_next_args["reachable"])).is_true()


func test_prewarm_spawns_every_vfx_prewarm_entry() -> void:
	await _flow.run(_window)
	var expected: PackedStringArray = VfxPrewarm.load_list()
	assert_int(expected.size()).is_greater(0)
	assert_array(_flow.prewarm_ids).is_equal(expected)
	assert_int(_flow.prewarmed).is_equal(expected.size())


func test_quality_manager_is_built_applied_and_published_on_app() -> void:
	var _s: Error = BootPrefs.new(PATH).set_quality_prefs({"quality_tier": "low"})
	await _flow.run(_window)
	assert_object(_flow.quality).is_not_null()
	assert_that(_flow.quality.current.id).is_equal(&"low")
	assert_object(App.quality).is_same(_flow.quality)


func test_benchmark_runs_in_the_prewarm_window_only_while_no_verdict_is_stored() -> void:
	_flow.benchmark_enabled = true
	await _flow.run(_window)
	assert_bool(_flow.quality.needs_benchmark()).is_false()   # first run measured and stored
	assert_that(_flow.prefs.quality_prefs().get("quality_auto_tier", "")).is_equal(String(_flow.quality.auto_tier))
	var again: BootFlow = auto_free(BootFlow.new()) as BootFlow
	add_child(again)
	again.prefs = BootPrefs.new(PATH)
	again.probe = _flow.probe
	await again.run(_window)
	assert_bool(again.quality.needs_benchmark()).is_false()   # the stored verdict is reused, no second run


func test_settings_hook_applies_prefs_only_when_the_quality_setting_changes() -> void:
	await _flow.run(_window)
	var q: QualityManager = _flow.quality
	q.monitoring = true
	q.set_preference(&"auto")
	var tier_before: StringName = q.current.id
	# a downshift (session ceiling) must survive saves that do not touch the quality setting
	q._cap = maxi(q.index_of(tier_before) - 1, 0)   # white-box: what a downshift sets
	var cap: int = q._cap
	assert_bool(_flow.on_settings_changed({"quality_tier": "auto", "audio_volume": 0.3})).is_false()
	assert_int(q._cap).is_equal(cap)
	assert_bool(_flow.on_settings_changed({"audio_volume": 0.5})).is_false()
	assert_int(q._cap).is_equal(cap)
	assert_bool(_flow.on_settings_changed({"quality_tier": "high"})).is_true()
	assert_int(q._cap).is_equal(-1)   # apply_prefs cleared it: an explicit choice
	assert_that(q.current.id).is_equal(&"high")
	assert_that(_flow.prefs.quality_prefs().get("quality_tier", "")).is_equal("high")
	assert_bool(_flow.on_settings_changed({"quality_tier": "high"})).is_false()


func test_web_without_activation_routes_through_the_start_gate() -> void:
	_flow.probe.is_web = true
	_flow.user_activated_override = 0
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	await _flow.run(_window)
	assert_that(_next).is_equal(ScreenId.START_GATE)
	assert_bool(bool(_next_args.get("native", false))).is_false()
	_flow.user_activated_override = 1
	await _flow.run(_window)
	assert_that(_next).is_equal(ScreenId.MAIN_MENU)
	assert_bool(bool(_next_args["native"])).is_false()


func test_web_without_a_gl_adapter_is_the_webgl2_error() -> void:
	_flow.probe.is_web = true
	_flow.probe.adapter_name = ""
	await _flow.run(_window)
	assert_that(_failed).is_equal(BootFlow.ERROR_NO_WEBGL2)
	assert_that(_next).is_equal(&"")


func test_blocked_storage_raises_the_storage_warning_and_still_boots() -> void:
	Saves.simulate_unavailable = true
	var warned: Array[bool] = [false]
	var _w: int = _flow.progress.connect(func(s: StringName, _f: float) -> void: warned[0] = warned[0] or s == BootFlow.WARN_STORAGE)
	await _flow.run(_window)
	assert_bool(_flow.storage_warning).is_true()
	assert_bool(warned[0]).is_true()
	assert_that(_next).is_equal(ScreenId.AGE_GATE)


func test_diagnose_content_names_the_def_files_that_do_not_parse() -> void:
	var dir: String = "user://test_boot_defs"
	var _m: Error = DirAccess.make_dir_recursive_absolute(dir)
	for pair: Array in [["good.json", "{\"a\": 1}"], ["bad.json", "{\"a\": 1} trailing"], ["note.txt", "x"]]:
		var f: FileAccess = FileAccess.open(dir.path_join(str(pair[0])), FileAccess.WRITE)
		f.store_string(str(pair[1]))
		f.close()
	assert_array(_flow.diagnose_content(dir)).is_equal(["bad.json"])
	for n: String in ["good.json", "bad.json", "note.txt"]:
		var _r: Error = DirAccess.remove_absolute(dir.path_join(n))
	var _d: Error = DirAccess.remove_absolute(dir)
