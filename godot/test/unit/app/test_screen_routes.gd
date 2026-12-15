extends GdUnitTestSuite
## APP-01 (UX-25 remainder): ScreenFlow routes the six static screens with their enter args; menu items, back, age
## prompt hand-off.

const PATH: String = "user://test_screen_routes.cfg"

var _host: Control
var _flow: ScreenFlow
var _boot: BootFlow


func before_test() -> void:
	_host = auto_free(Control.new()) as Control
	add_child(_host)
	_flow = auto_free(ScreenFlow.new()) as ScreenFlow
	add_child(_flow)
	_flow.setup(_host)
	_boot = auto_free(BootFlow.new()) as BootFlow
	add_child(_boot)
	_boot.prefs = BootPrefs.new(PATH)
	_boot.probe = QualityProbe.new()
	assert_int(ContentDB.load_all().ok as int).is_equal(1)
	ScreenRoutes.register_all(_flow, _boot)


func after_test() -> void:
	var _e: Error = DirAccess.remove_absolute(PATH)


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
