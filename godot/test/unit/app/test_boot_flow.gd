extends GdUnitTestSuite
## APP-01: BootFlow: state order, pre-warm spawns every vfx_prewarm entry, route hand-off, the settings hook (TA-31
## acceptance: apply_prefs only when the quality setting changes), web start gate and WebGL2 error.

const PATH: String = "user://test_boot_flow.cfg"
const SETTINGS: String = "user://test_boot_flow_settings.cfg"

var _window: Node
var _flow: BootFlow
var _seen: Array[StringName] = []
var _next: StringName = &""
var _next_args: Dictionary = {}
var _failed: StringName = &""

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	_app_settings = App.settings
	Engine.time_scale = 1.0
	App.offline_match = false   # MatchController suites leave it true; suite order varies per runner (TA-77)
	_window = auto_free(Node.new()) as Node
	add_child(_window)
	_flow = auto_free(BootFlow.new()) as BootFlow
	add_child(_flow)
	_flow.prefs = BootPrefs.new(PATH)
	_flow.benchmark_enabled = false
	_flow.settings_path = SETTINGS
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
	App.settings = _app_settings
	Engine.time_scale = 1.0
	Engine.max_fps = 0
	Saves.simulate_unavailable = false
	var _e: Error = DirAccess.remove_absolute(PATH)
	var _s: Error = DirAccess.remove_absolute(SETTINGS)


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


func test_prewarm_list_comes_from_vfx_prewarm_json() -> void:
	await _flow.run(_window)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(VfxPrewarm.LIST_PATH))
	var d: Dictionary = parsed
	var effects: Array = d["effects"]
	assert_int(_flow.prewarm_ids.size()).is_equal(effects.size())
	assert_int(_flow.prewarmed).is_equal(effects.size())
	for e: Variant in effects:
		assert_bool(_flow.prewarm_ids.has(str(e))).is_true()


func test_quality_manager_is_built_applied_and_published_on_app() -> void:
	var pre: SettingsModel = SettingsModel.new(SETTINGS)
	var _w: bool = pre.set_value(&"quality_tier", "low")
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


func test_boot_loads_binds_and_applies_the_settings() -> void:
	var pre: SettingsModel = SettingsModel.new(SETTINGS)
	var _a: bool = pre.set_value(&"game_speed", "75")
	var _b: bool = pre.set_value(&"text_scale", 1.25)
	await _flow.run(_window)
	assert_object(_flow.settings).is_not_null()
	assert_object(App.settings).is_same(_flow.settings)
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)   # the speed applies in an offline match only (A11Y-15)
	assert_float(_window.get_window().content_scale_factor).is_greater_equal(1.0)
	App.offline_match = true
	var _c: bool = _flow.settings.set_value(&"game_speed", "100")   # a later write re-applies inside a match
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)
	var _d: bool = _flow.settings.set_value(&"game_speed", "75")
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	App.offline_match = false
	Engine.time_scale = 1.0
	Engine.max_fps = 0


func test_only_a_quality_tier_write_calls_apply_prefs_so_a_downshift_survives_other_saves() -> void:
	await _flow.run(_window)
	var q: QualityManager = _flow.quality
	q._cap = 1   # white-box: the session ceiling a downshift sets
	var _a: bool = _flow.settings.set_value(&"vol_master", 0.5)
	var _b: bool = _flow.settings.set_value(&"text_scale", 1.1)
	assert_int(q._cap).is_equal(1)
	var _c: bool = _flow.settings.set_value(&"quality_tier", "high")
	assert_int(q._cap).is_equal(-1)
	assert_that(q.current.id).is_equal(&"high")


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
	assert_that(_next).is_equal(ScreenId.MAIN_MENU)   # nothing could remember the answer: no age prompt on every launch
	assert_bool(_flow.first_run()).is_false()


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


func test_the_browser_activation_answer_may_be_a_bool_or_a_number() -> void:
	_flow.probe.is_web = true
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	for answer: Variant in [true, 1.0, 1]:
		WebBridge.set_seams(1, func(_code: String) -> Variant: return answer)
		await _flow.run(_window)
		assert_that(_next).is_equal(ScreenId.MAIN_MENU)
	for answer: Variant in [false, 0.0]:
		WebBridge.set_seams(1, func(_code: String) -> Variant: return answer)
		await _flow.run(_window)
		assert_that(_next).is_equal(ScreenId.START_GATE)
	WebBridge.reset_seams()


func test_a_tier_change_reapplies_the_users_fps_cap_through_the_production_hook() -> void:
	await _flow.run(_window)
	var _a: bool = _flow.settings.set_value(&"fps_cap", "30")
	var q: QualityManager = _flow.quality
	var tier_cap: int = QualityApplier.max_fps_for(q.current, q.probe)
	Engine.max_fps = 999   # what a tier change would leave behind
	_flow._on_tier_changed(q.current, &"test")
	assert_int(Engine.max_fps).is_equal(SettingsApplier.effective_fps("30", tier_cap))
