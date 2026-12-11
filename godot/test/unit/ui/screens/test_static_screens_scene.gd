extends GdUnitTestSuite
## UX-25 scenes instantiate headless; every screen has an initial focus, buttons >= button_h_du, text >= the font floor,
## and the back and choice signals fire. Headless focus walk of the menu items (A11Y-13).

const DIR: String = "res://scenes/ui/screens/"


func before() -> void:
	assert_bool(ContentDB.load_all().ok).is_true()


func _make(file: String) -> Control:
	var s: Control = (load(DIR + file) as PackedScene).instantiate() as Control
	add_child(s)
	return s


func _walk(node: Node, out: Array[Control]) -> void:
	for c: Node in node.get_children():
		if c is Control:
			out.append(c as Control)
		_walk(c, out)


func _assert_floors(s: Control) -> void:
	var all: Array[Control] = []
	_walk(s, all)
	for c: Control in all:
		if c is Button:
			assert_float(c.custom_minimum_size.y).is_greater_equal(ScreenParams.param("button_h_du"))
		if c is Label and (c as Label).is_visible_in_tree():
			assert_int(c.get_theme_font_size(&"font_size")).is_greater_equal(int(HudMath.param("font_du_min")))


func test_every_static_scene_instantiates() -> void:
	for f: String in ["main_menu.tscn", "setup_skirmish.tscn", "campaign.tscn", "briefing.tscn",
			"replays.tscn", "about.tscn"]:
		var s: Control = _make(f)
		assert_object(s).is_not_null()
		s.free()


func test_main_menu_states_and_choice() -> void:
	var s: MainMenuScreen = _make("main_menu.tscn") as MainMenuScreen
	s.enter({"signed_in": false, "reachable": false, "native": true, "version": "1.0", "content_hash": "h", "git_sha": "s"})
	assert_int(s.state).is_equal(MenuModel.State.OFFLINE)
	assert_bool(s.button_of(&"online").disabled).is_true()
	assert_bool(s.button_of(&"campaign").disabled).is_false()
	assert_object(s.initial_focus()).is_same(s.button_of(&"skirmish"))
	assert_str(s.status_text()).is_equal(tr(&"ui.menu.status.offline"))
	assert_bool(s.footer_text().contains("1.0")).is_true()
	var picked: Array[StringName] = []
	s.item_chosen.connect(func(id: StringName) -> void: picked.append(id))
	s.button_of(&"replays").pressed.emit()
	assert_int(picked.size()).is_equal(1)
	assert_str(String(picked[0])).is_equal("replays")
	assert_bool(s.handle_back()).is_false()
	_assert_floors(s)
	s.free()


func test_main_menu_has_items_and_footer_before_enter() -> void:
	var s: MainMenuScreen = _make("main_menu.tscn") as MainMenuScreen
	assert_object(s.button_of(&"online")).is_not_null()
	assert_object(s.button_of(&"quit")).is_not_null()
	assert_bool(s.footer_text().contains("{version}")).is_false()
	s.free()


func test_main_menu_continue_leads_when_a_save_exists() -> void:
	var s: MainMenuScreen = _make("main_menu.tscn") as MainMenuScreen
	s.enter({"signed_in": true, "reachable": true, "continue_available": true, "native": false})
	assert_int(s.state).is_equal(MenuModel.State.CONTINUE_AVAILABLE)
	assert_object(s.button_of(&"continue")).is_not_null()
	assert_object(s.button_of(&"quit")).is_null()
	assert_object(s.initial_focus()).is_same(s.button_of(&"continue"))
	s.free()


func test_setup_clamps_and_starts_with_the_count() -> void:
	var s: SetupScreen = _make("setup_skirmish.tscn") as SetupScreen
	var caps: Dictionary = {"slots": 4, "units": 30, "structures": 30, "projectiles": 600, "wrecks": 60}
	s.enter({"caps": caps, "lite": true})
	assert_int(s.players).is_equal(2)
	assert_bool(s.can_start()).is_true()
	s._step(5)
	assert_int(s.players).is_equal(4)
	assert_bool(s._more.disabled).is_true()
	s._step(-9)
	assert_int(s.players).is_equal(2)
	assert_bool(s._fewer.disabled).is_true()
	assert_bool(s._notice.visible).is_true()
	var started: Array[int] = []
	s.start_requested.connect(func(n: int) -> void: started.append(n))
	s.start_button().pressed.emit()
	assert_int(started[0]).is_equal(2)
	assert_object(s.initial_focus()).is_same(s._more)
	_assert_floors(s)
	s.free()


func test_setup_native_has_no_cap_notice() -> void:
	var s: SetupScreen = _make("setup_skirmish.tscn") as SetupScreen
	s.enter({"caps": {"slots": 8}, "lite": false})
	assert_bool(s._notice.visible).is_false()
	assert_int(s.players).is_equal(2)
	s.free()


func test_campaign_locks_and_assist_toggles() -> void:
	var s: CampaignScreen = _make("campaign.tscn") as CampaignScreen
	s.enter({"missions": [{"id": "m1", "complete": true}, {"id": "m2", "complete": false},
			{"id": "m3", "complete": false}]})
	assert_int(s.mission_states()[0]).is_equal(CampaignModel.MissionState.COMPLETE)
	assert_int(s.mission_states()[1]).is_equal(CampaignModel.MissionState.AVAILABLE)
	assert_int(s.mission_states()[2]).is_equal(CampaignModel.MissionState.LOCKED)
	assert_bool(s.mission_button(2).disabled).is_true()
	assert_bool(s.mission_button(1).disabled).is_false()
	assert_object(s.initial_focus()).is_same(s.mission_button(0))
	var flips: Array[bool] = []
	s.assist_changed.connect(func(_id: StringName, on: bool) -> void: flips.append(on))
	assert_bool(s.assists[&"auto_dock"]).is_false()
	s.toggle_assist(&"auto_dock")
	assert_bool(s.assists[&"auto_dock"]).is_true()
	assert_bool(flips[0]).is_true()
	assert_bool(s.assist_button(&"auto_dock").button_pressed).is_true()
	var chosen: Array[StringName] = []
	s.mission_chosen.connect(func(id: StringName) -> void: chosen.append(id))
	s.mission_button(1).pressed.emit()
	assert_str(String(chosen[0])).is_equal("m2")
	assert_bool(s.handle_back()).is_true()
	_assert_floors(s)
	s.free()


func test_briefing_shows_the_mission_and_launches_it() -> void:
	var s: BriefingScreen = _make("briefing.tscn") as BriefingScreen
	s.enter({"mission": "m2"})
	assert_str(s.title_text()).is_equal(tr(&"ui.campaign.mission.m2"))
	var launched: Array[StringName] = []
	s.launch_requested.connect(func(id: StringName) -> void: launched.append(id))
	s.initial_focus().pressed.emit()
	assert_str(String(launched[0])).is_equal("m2")
	assert_bool(s.handle_back()).is_true()
	_assert_floors(s)
	s.free()


func test_replays_empty_and_incompatible_rows() -> void:
	var s: ReplaysScreen = _make("replays.tscn") as ReplaysScreen
	s.enter({"entries": [], "protocol_version": 7, "content_hash": "h1"})
	assert_int(s.state()).is_equal(ReplaysModel.ListState.EMPTY)
	assert_bool(s._empty.visible).is_true()
	s.enter({"entries": [{"name": "ok", "protocol": 7, "hash": "h1"},
			{"name": "old", "protocol": 6, "hash": "h1"}], "protocol_version": 7, "content_hash": "h1"})
	assert_int(s.state()).is_equal(ReplaysModel.ListState.LIST)
	assert_bool(s._empty.visible).is_false()
	assert_bool(s.row_button(0).disabled).is_false()
	assert_bool(s.row_button(1).disabled).is_true()
	assert_object(s.initial_focus()).is_same(s.row_button(0))
	var picked: Array[int] = []
	s.replay_chosen.connect(func(i: int) -> void: picked.append(i))
	s.row_button(0).pressed.emit()
	assert_int(picked[0]).is_equal(0)
	assert_bool(s.handle_back()).is_true()
	_assert_floors(s)
	s.free()


func test_about_shows_the_version() -> void:
	var s: AboutScreen = _make("about.tscn") as AboutScreen
	s.enter({"version": "1.0.0"})
	assert_str(s.version_text()).is_equal(tr(&"ui.about.version").format({"version": "1.0.0"}))
	assert_object(s.initial_focus()).is_not_null()
	var backs: Array[int] = [0]
	s.back_requested.connect(func() -> void: backs[0] += 1)
	assert_bool(s.handle_back()).is_true()
	assert_int(backs[0]).is_equal(1)
	_assert_floors(s)
	s.free()
