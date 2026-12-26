extends GdUnitTestSuite
## APP-01: SettingsApplier: the boot-time slice of the settings snapshot.

var _fps: int
var _speed: float
var _vol: float


func before_test() -> void:
	AppSavesBox.open("settings")
	_fps = Engine.max_fps
	_speed = Engine.time_scale
	_vol = AudioServer.get_bus_volume_db(0)


func after_test() -> void:
	Engine.max_fps = _fps
	Engine.time_scale = _speed
	AudioServer.set_bus_volume_db(0, _vol)
	AppSavesBox.close()


func test_volume_db_scales_on_top_of_the_bus_default() -> void:
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 1.0)).is_equal_approx(0.0, 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 0.5)).is_equal_approx(linear_to_db(0.5), 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MUSIC, 1.0)).is_equal_approx(AudioBuses.default_db(AudioBuses.MUSIC), 0.001)
	assert_float(SettingsApplier.volume_db(AudioBuses.MASTER, 0.0)).is_equal(SettingsApplier.MIN_DB)


func test_master_volume_reaches_the_audio_server() -> void:
	SettingsApplier.apply_audio({"vol_master": 0.5})
	assert_float(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(AudioBuses.MASTER))).is_equal_approx(linear_to_db(0.5), 0.01)


func test_effective_fps_is_the_smaller_of_the_user_cap_and_the_tier_cap() -> void:
	assert_int(SettingsApplier.effective_fps("60", 0)).is_equal(60)      # uncapped tier: the user's cap
	assert_int(SettingsApplier.effective_fps("120", 60)).is_equal(60)    # never above the tier's own cap
	assert_int(SettingsApplier.effective_fps("30", 60)).is_equal(30)     # lower
	assert_int(SettingsApplier.effective_fps("none", 60)).is_equal(60)   # none: the tier's cap
	assert_int(SettingsApplier.effective_fps("none", 0)).is_equal(0)
	assert_int(SettingsApplier.effective_fps("junk", 30)).is_equal(30)


func _manager(tier: StringName) -> QualityManager:
	var vp: SubViewport = auto_free(SubViewport.new()) as SubViewport
	add_child(vp)
	var q: QualityManager = auto_free(QualityManager.new()) as QualityManager
	add_child(q)
	var probe: QualityProbe = QualityProbe.new()
	probe.processor_count = 12
	assert_int(q.setup(Ai16Kit.content().quality_tiers, probe, vp)).is_equal(OK)
	q.set_preference(tier)
	return q


func test_apply_fps_raise_lower_none_and_a_downshift_keep_the_users_cap() -> void:
	var q: QualityManager = _manager(&"high")   # HIGH: uncapped (max_fps 0)
	SettingsApplier.apply_fps({"fps_cap": "60"}, q)
	assert_int(Engine.max_fps).is_equal(60)
	SettingsApplier.apply_fps({"fps_cap": "120"}, q)   # raise: takes effect against an uncapped tier
	assert_int(Engine.max_fps).is_equal(120)
	SettingsApplier.apply_fps({"fps_cap": "30"}, q)    # lower
	assert_int(Engine.max_fps).is_equal(30)
	SettingsApplier.apply_fps({"fps_cap": "none"}, q)  # none: back to the tier's cap
	assert_int(Engine.max_fps).is_equal(QualityApplier.max_fps_for(q.current, q.probe))
	# a tier change resets max_fps to the tier's cap; the host re-applies the user's cap (BootFlow.tier_changed hook)
	var prefs: Dictionary = {"fps_cap": "120"}
	var _c: int = q.tier_changed.connect(func(_t: QualityTierDef, _w: StringName) -> void: SettingsApplier.apply_fps(prefs, q))
	SettingsApplier.apply_fps(prefs, q)
	q.set_preference(&"low")   # a downshift to the phone-class tier
	var low_cap: int = QualityApplier.max_fps_for(q.current, q.probe)
	assert_int(Engine.max_fps).is_equal(SettingsApplier.effective_fps("120", low_cap))
	assert_int(Engine.max_fps).is_less_equal(maxi(low_cap, 1) if low_cap > 0 else 120)


func test_game_speed_and_missing_keys() -> void:
	assert_float(SettingsApplier.game_speed({"game_speed": "75"})).is_equal_approx(0.75, 0.001)
	assert_float(SettingsApplier.game_speed({})).is_equal_approx(1.0, 0.001)
	SettingsApplier.apply_game_speed({"game_speed": "75"}, true)
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	SettingsApplier.apply_game_speed({"game_speed": "75"}, false)   # menus and online: never slowed (A11Y-15)
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)


func test_text_scale_sets_the_window_factor() -> void:
	var win: Window = auto_free(Window.new()) as Window
	win.size = Vector2i(1280, 720)
	assert_float(SettingsApplier.apply_text_scale({}, win)).is_equal(0.0)
	var f: float = SettingsApplier.apply_text_scale({"text_scale": 1.2}, win)
	assert_float(win.content_scale_factor).is_equal_approx(f, 0.0001)
	assert_float(f).is_greater(0.0)


func test_game_speed_applies_on_an_offline_match_start_and_resets_for_any_other_entry() -> void:
	var settings: SettingsModel = SettingsModel.new("user://test_settings_applier.cfg")
	var _w: bool = settings.set_value(&"game_speed", "75")
	var old: SettingsStore = App.settings
	App.settings = settings
	var mc: MatchController = auto_free(MatchController.new()) as MatchController
	var setup: MatchSetup = MatchSetup.new()
	setup.map_id = &"cradle"
	setup.seed_value = 11
	var _a: MatchSetup = setup.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = setup.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"normal"))
	assert_bool(mc.start(setup, Ai16Kit.content()).ok).is_true()
	assert_bool(App.offline_match).is_true()
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	# entering the menu (BootRoot.screen_changed) resets it
	var root: BootRoot = auto_free(BootRoot.new()) as BootRoot
	root.auto_run = false
	add_child(root)
	root.flow.screen_changed.emit(ScreenId.MAIN_MENU, {})
	assert_bool(App.offline_match).is_false()
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)
	App.settings = old
	var _r: Error = DirAccess.remove_absolute("user://test_settings_applier.cfg")


func test_pause_settings_keep_the_match_speed_and_a_changed_speed_applies_on_return() -> void:
	var settings: SettingsModel = SettingsModel.new("user://test_settings_applier2.cfg")
	var _w: bool = settings.set_value(&"game_speed", "75")
	var old: SettingsStore = App.settings
	App.settings = settings
	var root: BootRoot = auto_free(BootRoot.new()) as BootRoot
	root.auto_run = false
	add_child(root)
	App.offline_match = true
	Engine.time_scale = 0.75
	for id: StringName in [ScreenId.PAUSE, ScreenId.SETTINGS, ScreenId.PAUSE, ScreenId.SAVE_LOAD, ScreenId.PAUSE, ScreenId.MATCH]:
		root.flow.screen_changed.emit(id, {})
		assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	root.flow.screen_changed.emit(ScreenId.PAUSE, {})
	root.flow.screen_changed.emit(ScreenId.SETTINGS, {})
	var _c: bool = settings.set_value(&"game_speed", "100")   # changed in pause Settings
	root.flow.screen_changed.emit(ScreenId.PAUSE, {})
	root.flow.screen_changed.emit(ScreenId.MATCH, {})
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)
	var _d: bool = settings.set_value(&"game_speed", "75")
	root.flow.screen_changed.emit(ScreenId.MATCH, {})
	assert_float(Engine.time_scale).is_equal_approx(0.75, 0.001)
	root.flow.screen_changed.emit(ScreenId.MAIN_MENU, {})
	assert_bool(App.offline_match).is_false()
	assert_float(Engine.time_scale).is_equal_approx(1.0, 0.001)
	App.settings = old
	var _r: Error = DirAccess.remove_absolute("user://test_settings_applier2.cfg")
