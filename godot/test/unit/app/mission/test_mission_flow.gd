extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-03: campaign map -> briefing -> LOADING -> MATCH -> Results -> menu through the real `BootRoot` screens with the
## fixture mission: the prompter (20 / 45 / 90 s, R3 skip without the ping wheel), the objective panel, the alert beat, the
## pause menu's Save and the menu's Continue, the medal and the unlocked map, and a first run that cannot start.

const DIR: String = "res://test/unit/app/mission/"
const PATH: String = "user://test_mission_flow.cfg"
const SETTINGS: String = "user://test_mission_flow_settings.cfg"
const PROGRESS: String = "user://test_mission_flow_progress.cfg"
const FRAMES_MAX: int = 3000

var _root: BootRoot
var _scale: float = 1.0
var _fps: int = 0


func before_test() -> void:
	MissionCatalog.dir = DIR
	CampaignProgress.path = PROGRESS
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	AppSavesBox.open("mission_flow")
	var _r: Error = DirAccess.remove_absolute(PROGRESS)
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	_root.match_flow.end_delay_s = 0.0
	var _m: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))


func after_test() -> void:
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR
	CampaignProgress.path = CampaignProgress.DEFAULT_PATH
	for p: String in [PATH, SETTINGS, PROGRESS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


func _screen() -> Control:
	var host: ScreenHost = _root.flow.current as ScreenHost
	return host.inner if host != null else _root.flow.current


func _until(cond: Callable) -> bool:
	for _i: int in FRAMES_MAX:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


func _on(id: StringName) -> bool:
	return await _until(func() -> bool: return _root.flow.current_id == id)


func _controller() -> MissionMatchController:
	return _root.match_flow.host.controller as MissionMatchController


func _mission_ui() -> MissionUi:
	return _root.match_flow.host.mission_ui


func _to_campaign() -> CampaignScreen:
	var _a: bool = ScreenRoutes.on_menu_item(_root.flow, _root.boot, MenuModel.CAMPAIGN)
	return _screen() as CampaignScreen


## Campaign map -> briefing -> Launch, up to the running match.
func _launch() -> bool:
	_to_campaign().mission_chosen.emit(&"m1")
	var briefing: BriefingScreen = _screen() as BriefingScreen
	briefing.launch_requested.emit(&"m1")
	return await _on(ScreenId.MATCH) and await _until(func() -> bool: return _controller().possessed_id != 0)


func _win() -> void:
	var mc: MissionMatchController = _controller()
	var _r: CommandResult = mc.release()
	assert_bool(await _until(func() -> bool: return mc.mission.runtime.objective_states()[0].is_pending() == false)).is_true()
	_root.match_flow.host.rig.tier_changed.emit(CameraRig.Tier.COMMANDER)


func test_campaign_to_results_with_prompts_skip_and_alert_beat() -> void:
	assert_bool((_to_campaign().mission_button(1)).disabled).is_true()
	_root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))
	_to_campaign().mission_chosen.emit(&"m1")
	var briefing: BriefingScreen = _screen() as BriefingScreen
	var toggle: Button = briefing.assist_button("economy")
	assert_object(toggle).is_not_null()
	toggle.button_pressed = true
	assert_array(Array(briefing.assists_on)).is_equal(["economy"])
	briefing.launch_requested.emit(&"m1")
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	var mc: MissionMatchController = _controller()
	assert_bool(mc.mission.runtime.assist_used()).is_true()
	assert_bool(await _until(func() -> bool: return mc.possessed_id != 0)).is_true()
	var ui: MissionUi = _mission_ui()
	var rig: CameraRig = _root.match_flow.host.rig
	assert_int(rig.driver.followed_id()).is_equal(mc.possessed_id)   # the camera starts on the trainer
	assert_float(rig.driver.chase.xform.origin.length()).is_greater(Sphere.PLANET_RADIUS * 0.5)
	assert_int(ui.hud.row_texts().size()).is_equal(4)   # three objectives and the fail line
	assert_str(ui.hud.row_texts()[0]).contains(tr(&"ui.mission.obj.release"))
	var p: OnboardingPrompter = mc.mission.prompter
	assert_str(String(p.current().id)).is_equal("take_off")
	assert_str(ui.prompt_view.text()).is_not_empty()
	ui._process(21.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.PULSE)
	ui._process(25.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.ARROW)
	var wheel: Array[StringName] = []
	var _w: int = mc.router.intent.connect(func(k: StringName, _d: Dictionary) -> void: wheel.append(k))
	mc.router.rts_actions.out.call(Intents.PING_WHEEL, {Intents.K_OPEN: true})
	mc.router.rts_actions.out.call(Intents.PING_WHEEL, {Intents.K_OPEN: false})
	assert_array(wheel).has_size(2)   # no skip offered yet: the wheel opens as always
	ui._process(45.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.SKIP)
	assert_bool(ui.prompt_view.skip_button().visible).is_true()
	wheel.clear()
	mc.router.rts_actions.out.call(Intents.PING_WHEEL, {Intents.K_OPEN: true})
	mc.router.rts_actions.out.call(Intents.PING_WHEEL, {Intents.K_OPEN: false})
	mc.router.rts_actions.out.call(Intents.PING, {})
	assert_array(wheel).is_equal([Intents.PING])
	mc.router.input_class_changed.emit(InputClass.Kind.TOUCH)
	assert_int(p.input_kind).is_equal(InputClass.Kind.TOUCH)
	# A-197: from the beat before it, the alert beat has a chip to tap; a won mission waits there for the tap.
	_to_beat(p, &"camera")
	ui._process(0.1)
	var chips: Array[AlertItem] = ui.ui_host.feed_view.feed.items.filter(
			func(i: AlertItem) -> bool: return i.kind == AlertKind.Kind.HARVESTER_ATTACKED)
	assert_int(chips.size()).is_equal(1)
	await _win()
	assert_bool(await _until(func() -> bool: return mc.mission.result() == MissionRuntime.Result.WON)).is_true()
	for _i: int in 5:
		await get_tree().process_frame
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	assert_str(String(p.current().id)).is_equal("alert_jump")
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("bronze")   # kept from the moment it was won
	ui.ui_host.feed_view.jump_requested.emit(chips[0])
	assert_bool(await _on(ScreenId.RESULTS)).is_true()
	var results: ResultsScreen = _screen() as ResultsScreen
	assert_str(String(results.outcome_key())).is_equal("ui.results.mission_complete")
	assert_str(results.mission["medal"]).is_equal("bronze")
	assert_int((results.mission["objectives"] as Array).size()).is_equal(3)
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("bronze")
	results.menu_requested.emit()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MAIN_MENU))
	assert_object(_root.match_flow.host).is_null()
	assert_str(_to_campaign().mission_button(0).text).contains(tr(&"ui.campaign.state.complete"))


func test_a_failed_mission_reaches_results_and_nothing_is_recorded() -> void:
	var request: MatchRequest = MissionEntry.request({"mission": "m1"})
	request.debug_commands = true
	assert_bool(MatchFlow.launch(_root.flow, request)).is_true()
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	var mc: MissionMatchController = _controller()
	var core: int = mc.mission.spawner.entity_id(0)
	var _k: CommandResult = mc.world().apply_command(CommandPayload.debug_set(0, core, CommandPayload.SET_KILL, 0.0))
	assert_bool(await _on(ScreenId.RESULTS)).is_true()
	var results: ResultsScreen = _screen() as ResultsScreen
	assert_str(String(results.outcome_key())).is_equal("ui.results.mission_failed")
	assert_str(results.mission["lost_by"]).is_equal(tr(&"ui.mission.fail.core_lost"))
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_empty()


func test_pause_save_menu_continue_keeps_the_mission() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	mc.mission.prompter.advance(21.0)
	var _r: CommandResult = mc.release()
	assert_bool(await _until(func() -> bool: return mc.mission.runtime.objective_states()[0].is_pending() == false)).is_true()
	var _p: bool = _root.flow.back()
	var pause: PauseScreen = _screen() as PauseScreen
	pause.item_chosen.emit(&"save")
	(_screen() as SaveLoadScreen).slot_chosen.emit(&"slot1")
	assert_bool(MatchSaves.has(&"slot1")).is_true()
	while _root.flow.current_id != ScreenId.PAUSE:
		_p = _root.flow.back()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	(_screen() as MainMenuScreen).item_chosen.emit(MenuModel.CONTINUE)
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	var loaded: MissionMatchController = _controller()
	assert_int(loaded.mission.runtime.objective_states()[0].status).is_equal(ObjectiveState.Status.DONE)
	assert_int(loaded.possessed_id).is_equal(0)   # released before the save: the host does not take the trainer back
	assert_str(String(loaded.mission.prompter.current().id)).is_not_empty()
	assert_bool(await _until(func() -> bool: return loaded.tick() > 10)).is_true()
	assert_int(loaded.possessed_id).is_equal(0)


func test_a_mission_that_cannot_start_returns_quietly_on_a_first_run() -> void:
	var _a: bool = _root.flow.start(ScreenId.LOADING, {"mission": "m9", "mode": "campaign", "first_run": true})
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_str((_screen() as MainMenuScreen).status_text()).is_equal(tr(&"ui.menu.notice.first_mission_failed"))
	var _b: bool = _root.flow.start(ScreenId.LOADING, {"mission": "m9", "mode": "campaign"})
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_str((_screen() as MainMenuScreen).status_text()).is_equal(tr(&"ui.menu.notice.load_failed"))


func test_leaving_during_the_alert_beat_keeps_the_medal() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	_to_beat(mc.mission.prompter, &"camera")
	await _win()
	assert_bool(await _until(func() -> bool: return mc.mission.result() == MissionRuntime.Result.WON)).is_true()
	var _p: bool = _root.flow.back()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MAIN_MENU))
	assert_str(String(CampaignProgress.medal_of(&"m01_fixture"))).is_equal("bronze")
	assert_bool((_to_campaign().mission_button(1)).disabled).is_false()


func test_the_next_unit_overlay_closes_when_a_unit_is_possessed() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	var ui: MatchUiHost = _root.match_flow.host.ui_host
	var turret: int = mc.mission.spawner.entity_id(2)
	# The host has to have seen a unit flown: the first trainer is possessed before it is bound.
	for id: int in [0, turret, 0]:
		var _r: CommandResult = mc.release() if id == 0 else mc.possess(id)
		assert_bool(await _until(func() -> bool: return mc.possessed_id == id)).is_true()
	ui._on_death_cam_done(mc.view().pos(turret))
	assert_bool(ui.chooser_view.visible).is_true()
	assert_int(mc.possess(turret).code).is_equal(CommandResult.Code.ACCEPTED)
	assert_bool(await _until(func() -> bool: return mc.possessed_id == turret)).is_true()
	assert_bool(ui.chooser_view.visible).is_false()
	assert_bool(ui.chooser_view.chooser.open).is_false()   # its keys and pad buttons are free again


func test_pause_stops_the_prompt_time_and_drops_a_held_skip() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	var p: OnboardingPrompter = mc.mission.prompter
	var ui: MissionUi = _mission_ui()
	mc.set_paused(true)
	ui._process(100.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.NONE)
	mc.set_paused(false)
	ui._process(91.0)
	assert_int(p.level()).is_equal(OnboardingPrompter.Level.SKIP)
	var step: StringName = p.current().id
	p.hold_skip(true)
	mc.set_paused(true)
	mc.set_paused(false)
	p.advance(2.0)
	assert_str(String(p.current().id)).is_equal(String(step))


func test_pings_dialogue_and_invert_pitch_reach_their_places() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	var ui: MissionUi = _mission_ui()
	mc.mission._pings.append({"slot": 0, "ping": 0, "dir": Vector3.UP})
	var _d: bool = mc.mission._dialogue.append("ui.mission.fly_new")
	assert_bool(await _until(func() -> bool: return ui.hud.dialogue_text() == tr(&"ui.mission.fly_new"))).is_true()
	var pings: Array[AlertItem] = ui.ui_host.feed_view.feed.items.filter(
			func(i: AlertItem) -> bool: return i.kind == AlertKind.Kind.TEAMMATE_PING)
	assert_int(pings.size()).is_equal(1)
	_to_beat(mc.mission.prompter, &"climb")
	assert_bool(App.settings.snapshot()["invert_pitch"]).is_false()
	var input: PilotInput = PilotInput.new()
	input.pitch = -1.0
	mc.router.pilot_input.emit(input)
	assert_bool(App.settings.snapshot()["invert_pitch"]).is_true()
	var _r: bool = App.settings.set_value(&"invert_pitch", false)


func test_an_offered_ship_and_the_skip_keep_the_pointer_free_in_flight() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	var ui: MissionUi = _mission_ui()
	var cursor: CommandCursor = _root.match_flow.host.command.cursor
	var mouse: Array[Input.MouseMode] = [Input.MOUSE_MODE_VISIBLE]
	var changes: Array[int] = [0]
	cursor.set_mode_hook = func(m: Input.MouseMode) -> void:
		mouse[0] = m
		changes[0] += 1
	cursor.get_mode_hook = func() -> Input.MouseMode: return mouse[0]
	mc.router.set_match_input_class(-1)
	assert_bool(await _until(func() -> bool: return mouse[0] == Input.MOUSE_MODE_CAPTURED)).is_true()
	ui._process(91.0)                                  # the card now offers Skip
	assert_bool(await _until(func() -> bool: return mouse[0] == Input.MOUSE_MODE_VISIBLE)).is_true()
	mc.mission.prompter.skip()
	assert_bool(await _until(func() -> bool: return mouse[0] == Input.MOUSE_MODE_CAPTURED)).is_true()
	mc.mission.offer_id = mc.mission.spawner.entity_id(2)
	changes[0] = 0
	for _i: int in 20:
		await get_tree().process_frame
	assert_int(mouse[0]).is_equal(Input.MOUSE_MODE_VISIBLE)
	assert_int(changes[0]).is_equal(1)                 # one owner: freed once, not fought over
	mc.mission.offer_id = 0
	assert_bool(await _until(func() -> bool: return mouse[0] == Input.MOUSE_MODE_CAPTURED)).is_true()


func test_the_offered_ship_is_taken_by_pad_and_key() -> void:
	assert_bool(await _launch()).is_true()
	var mc: MissionMatchController = _controller()
	var ui: MissionUi = _mission_ui()
	var turret: int = mc.mission.spawner.entity_id(2)
	var pad: InputEventJoypadButton = InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_DPAD_UP
	pad.pressed = true
	var key: InputEventKey = InputEventKey.new()
	key.physical_keycode = KEY_ENTER
	key.pressed = true
	for e: InputEvent in [pad, key]:
		var _r: CommandResult = mc.release()
		assert_bool(await _until(func() -> bool: return mc.possessed_id == 0)).is_true()
		ui._input(e)
		assert_int(mc.possessed_id).is_equal(0)   # nothing offered: the button is not ours
		mc.mission.offer_id = turret
		ui._input(e)
		assert_bool(await _until(func() -> bool: return mc.possessed_id == turret)).is_true()
		assert_int(mc.mission.offer_id).is_equal(0)


func test_the_gates_are_drawn_and_advance() -> void:
	_to_campaign().mission_chosen.emit(&"m1")
	var request: MatchRequest = MissionEntry.request({"mission": "m4"})
	_root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))
	assert_bool(MatchFlow.launch(_root.flow, request)).is_true()
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	var ui: MissionUi = _mission_ui()
	assert_bool(ui.rings.ring(0).visible and ui.rings.ring(1).visible).is_true()
	_controller().mission.gate_objective().index = 1
	assert_bool(await _until(func() -> bool: return not ui.rings.ring(0).visible)).is_true()
	assert_bool(ui.rings.ring(1).visible).is_true()


func _to_beat(p: OnboardingPrompter, id: StringName) -> void:
	var state: Dictionary = p.to_state()
	var beats: Array[OnboardingStep] = OnboardingBeats.steps(&"m01_landfall")
	for i: int in beats.size():
		if beats[i].id == id:
			state.merge({"index": i, "have": 0, "level": 0, "idle_s": 0.0}, true)
	assert_bool(p.from_state(state)).is_true()
