extends GdUnitTestSuite
## APP-01 (UX-25 remainder): ScreenFlow routes the six static screens with their enter args; menu items, back, age
## prompt hand-off.

const PATH: String = "user://test_screen_routes.cfg"
const SETTINGS: String = "user://test_screen_routes_settings.cfg"

var _host: Control
var _flow: ScreenFlow
var _boot: BootFlow

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	_app_settings = App.settings
	_host = auto_free(Control.new()) as Control
	add_child(_host)
	_flow = auto_free(ScreenFlow.new()) as ScreenFlow
	add_child(_flow)
	_flow.setup(_host)
	_boot = auto_free(BootFlow.new()) as BootFlow
	add_child(_boot)
	_boot.prefs = BootPrefs.new(PATH)
	_boot.probe = QualityProbe.new()
	_boot.settings = SettingsModel.new(SETTINGS)
	assert_int(ContentDB.load_all().ok as int).is_equal(1)
	ScreenRoutes.register_all(_flow, _boot)


func after_test() -> void:
	App.settings = _app_settings
	Engine.time_scale = 1.0
	Engine.max_fps = 0
	var _e: Error = DirAccess.remove_absolute(PATH)
	var _s: Error = DirAccess.remove_absolute(SETTINGS)


func _inner() -> Control:
	return (_flow.current as ScreenHost).inner


func test_the_six_static_screens_register_and_enter_with_args() -> void:
	assert_bool(_flow.start(ScreenId.MAIN_MENU, _boot.menu_args())).is_true()
	assert_object(_inner()).is_instanceof(MainMenuScreen)
	assert_str((_inner() as MainMenuScreen).footer_text()).contains(str(_boot.menu_args()["version"]))
	for pair: Array in [
			[MenuModel.SKIRMISH, ScreenId.SETUP_SKIRMISH, SetupScreen],
			[MenuModel.CAMPAIGN, ScreenId.CAMPAIGN, CampaignScreen],
			[MenuModel.REPLAYS, ScreenId.REPLAYS, ReplaysScreen],
			[MenuModel.ABOUT, ScreenId.ABOUT, AboutScreen]]:
		assert_bool(ScreenRoutes.on_menu_item(_flow, _boot, pair[0])).is_true()
		assert_that(_flow.current_id).is_equal(pair[1])
		assert_object(_inner()).is_instanceof(pair[2])
		assert_bool(_flow.back()).is_true()
		assert_that(_flow.current_id).is_equal(ScreenId.MAIN_MENU)


func test_args_reach_the_screens() -> void:
	var _s: bool = _flow.start(ScreenId.MAIN_MENU, _boot.menu_args())
	var _g: bool = ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.SKIRMISH)
	var setup: SetupScreen = _inner() as SetupScreen
	assert_int(setup.players).is_greater_equal(1)
	var caps: Dictionary = ScreenRoutes.args_for(ScreenId.SETUP_SKIRMISH, _boot)["caps"]
	assert_int(int(caps["slots"])).is_equal(ContentDB.caps(Config.default_offline_caps_profile()).slots)
	var missions: Array = ScreenRoutes.args_for(ScreenId.CAMPAIGN, _boot)["missions"]
	assert_int(missions.size()).is_equal(StaticParams.id_list("mission_ids").size())
	assert_dict(ScreenRoutes.args_for(ScreenId.REPLAYS, _boot)).contains_keys(["entries", "protocol_version", "content_hash"])
	assert_dict(ScreenRoutes.args_for(ScreenId.ABOUT, _boot)).contains_keys(["version"])


func test_campaign_to_briefing_and_screens_have_initial_focus() -> void:
	var _s: bool = _flow.start(ScreenId.MAIN_MENU, _boot.menu_args())
	var _g: bool = ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.CAMPAIGN)
	var camp: CampaignScreen = _inner() as CampaignScreen
	camp.mission_chosen.emit(&"m1")
	assert_that(_flow.current_id).is_equal(ScreenId.BRIEFING)
	assert_object(_inner()).is_instanceof(BriefingScreen)
	assert_that((_inner() as BriefingScreen).mission).is_equal(&"m1")
	assert_object(_flow.current.get_viewport().gui_get_focus_owner()).is_not_null()
	assert_bool(_flow.back()).is_true()
	assert_that(_flow.current_id).is_equal(ScreenId.CAMPAIGN)


func test_back_requested_pops_and_unrouted_items_do_nothing() -> void:
	var _s: bool = _flow.start(ScreenId.MAIN_MENU, _boot.menu_args())
	var _g: bool = ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.ABOUT)
	(_inner() as AboutScreen).back_requested.emit()
	assert_that(_flow.current_id).is_equal(ScreenId.MAIN_MENU)
	assert_bool(ScreenRoutes.on_menu_item(_flow, _boot, &"nonsense")).is_false()
	assert_bool(ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.COOP)).is_false()   # no scene yet: go refuses
	assert_that(_flow.current_id).is_equal(ScreenId.MAIN_MENU)


func test_quit_item_asks_the_flow_to_quit() -> void:
	var quits: Array[int] = [0]
	var _c: int = _flow.quit_requested.connect(func() -> void: quits[0] += 1)
	assert_bool(ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.QUIT)).is_true()
	assert_int(quits[0]).is_equal(1)


func test_age_prompt_confirm_stores_the_band_and_goes_to_the_menu_without_a_mission() -> void:
	var _s: bool = _flow.start(ScreenId.AGE_GATE, {})
	var gate: AgeGateScreen = _flow.current as AgeGateScreen
	gate.now_year = 2026
	gate.set_year_text("1990")
	assert_bool(gate.confirm()).is_true()
	assert_that(_flow.current_id).is_equal(ScreenId.MAIN_MENU)   # no m01 mission file shipped yet
	assert_that(_boot.prefs.age_band()).is_equal(&"18_plus")
	assert_bool(_boot.prefs.is_first_run()).is_false()


func test_start_gate_tap_continues_to_the_age_prompt_on_a_first_run() -> void:
	var _s: bool = _flow.start(ScreenId.START_GATE, {})
	(_flow.current as StartGateScreen).started.emit()
	assert_that(_flow.current_id).is_equal(ScreenId.AGE_GATE)


func test_settings_screen_is_hosted_with_the_store_and_its_five_signals_route() -> void:
	var _s: bool = _flow.start(ScreenId.MAIN_MENU, _boot.menu_args())
	assert_bool(ScreenRoutes.on_menu_item(_flow, _boot, MenuModel.SETTINGS)).is_true()
	assert_that(_flow.current_id).is_equal(ScreenId.SETTINGS)
	var screen: SettingsScreen = _inner() as SettingsScreen
	assert_object(screen).is_not_null()
	assert_object(screen.store).is_same(_boot.settings)
	var remaps: Array[int] = [0]
	var _c: int = _boot.remap_requested.connect(func() -> void: remaps[0] += 1)
	screen.remap_requested.emit()
	assert_int(remaps[0]).is_equal(1)
	_boot.settings.set_signed_in(true)
	screen.sign_out_requested.emit()
	assert_bool(_boot.settings.signed_in).is_false()
	for pair: Array in [[&"sign_in_requested", ScreenId.ACCOUNT], [&"delete_account_requested", ScreenId.PROFILE]]:
		screen.emit_signal(pair[0])   # no scene for these yet: the flow refuses and stays on Settings
		assert_that(_flow.current_id).is_equal(ScreenId.SETTINGS)
		assert_bool(ScreenId.targets(ScreenId.SETTINGS).has(pair[1])).is_true()
	screen.back_requested.emit()
	assert_that(_flow.current_id).is_equal(ScreenId.MAIN_MENU)


func _to_pause() -> PauseScreen:
	_flow.register(ScreenId.MATCH, func() -> FlowScreen: return FlowScreen.new())
	assert_bool(_flow.start(ScreenId.MATCH)).is_true()
	assert_bool(_flow.go(ScreenId.PAUSE)).is_true()
	return _inner() as PauseScreen


func test_pause_screen_is_wired_with_its_offline_items() -> void:
	var pause: PauseScreen = _to_pause()
	assert_object(pause).is_not_null()
	assert_bool(pause.button_of(&"players").disabled).is_false()
	assert_bool(pause.button_of(&"save").disabled).is_false()


func test_pause_resume_pops_and_unhandled_items_are_forwarded() -> void:
	var _p: PauseScreen = _to_pause()
	var asked: Array[StringName] = []
	var _c: int = _boot.pause_item.connect(func(id: StringName) -> void: asked.append(id))
	assert_bool(ScreenRoutes.on_pause_item(_flow, _boot, &"chat")).is_false()
	assert_array(asked).is_equal([&"chat"])
	assert_bool(ScreenRoutes.on_pause_item(_flow, _boot, &"resume")).is_true()
	assert_that(_flow.current_id).is_equal(ScreenId.MATCH)
