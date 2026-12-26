extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-04: menu -> Skirmish setup -> LOADING -> MATCH -> pause / save / load / Continue -> Results -> menu through the real
## `BootRoot` screens, headless; no node survives a match.

const PATH: String = "user://test_match_flow.cfg"
const SETTINGS: String = "user://test_match_flow_settings.cfg"
const FRAMES_MAX: int = 3000

var _root: BootRoot
var _scale: float = 1.0
var _fps: int = 0

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	_app_settings = App.settings
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	AppSavesBox.open("flow")
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	_root.match_flow.end_delay_s = 0.0


func after_test() -> void:
	App.settings = _app_settings
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false
	for p: String in [PATH, SETTINGS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


## Pause -> Save / Load -> the screen.
func _slots(item: StringName) -> SaveLoadScreen:
	var _p: bool = _root.flow.back()
	(_screen() as PauseScreen).item_chosen.emit(item)
	return _screen() as SaveLoadScreen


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


func _tiny(debug: bool = true) -> MatchRequest:
	var r: MatchRequest = MatchRequest.skirmish(AppOnlineRig.setup_tiny())
	r.debug_commands = debug
	return r


func _controller() -> MatchController:
	return _root.match_flow.host.controller


func _start_tiny() -> bool:
	if not MatchFlow.launch(_root.flow, _tiny()):
		return false
	return await _on(ScreenId.MATCH)


## `launch` is taken from the menu only along a LOADING edge, so tests start from the main menu.
func _to_menu() -> void:
	var _s: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))


func _win() -> void:
	var w: SimWorld = _controller().world()
	var core: int = _root.match_flow.host.content.entity_index[&"core"]
	for id: int in w.view().structures():
		if w.view().team(id) == 1 and w.view().def_id(id) == core:
			var _r: CommandResult = w.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))


func test_the_setup_screen_starts_a_skirmish_that_waits_for_the_warm_view() -> void:
	assert_bool(ScreenRoutes.on_menu_item(_root.flow, _root.boot, MenuModel.SKIRMISH)).is_true()
	var setup: SetupScreen = _screen() as SetupScreen
	assert_str(String(setup.map_id)).is_equal("cradle")
	assert_str(String(setup.difficulty)).is_equal("normal")
	setup.difficulty_button().pressed.emit()
	assert_str(String(setup.difficulty)).is_equal("hard")
	setup.map_button().pressed.emit()
	assert_str(String(setup.map_id)).is_equal("anvil")
	setup.start_button().pressed.emit()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.LOADING))
	var loading: LoadingScreen = _screen() as LoadingScreen
	assert_bool(await _until(func() -> bool: return _root.match_flow.stage == MatchFlow.Stage.WARM)).is_true()
	assert_float(loading.model.map01).is_equal(1.0)
	assert_int(_controller().tick()).is_equal(1)   # the sim waits for the view
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.LOADING))
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	assert_int(_root.match_flow.warm_frames).is_greater_equal(int(ScreenParams.param("warm_frames")))
	assert_bool(_root.match_flow.host.planet_settled()).is_true()
	var mc: MatchController = _controller()
	assert_str(String(mc.setup.map_id)).is_equal("anvil")
	assert_int(mc.setup.slots.size()).is_equal(2)
	assert_int(mc.setup.slot_of(2).kind).is_equal(PlayerTable.KIND_BOT)
	assert_str(String(mc.setup.slot_of(2).difficulty)).is_equal("hard")
	assert_object(_root.boot.pause_host).is_same(_root.match_flow.host.ui_host)
	assert_bool(await _until(func() -> bool: return mc.tick() > 5)).is_true()


func test_pause_quit_and_results_free_the_match_and_three_in_a_row_leak_nothing() -> void:
	var nodes: PackedInt32Array = PackedInt32Array()
	for i: int in 3:
		_to_menu()
		assert_bool(await _start_tiny()).is_true()
		var mc: MatchController = _controller()
		assert_bool(_root.flow.back()).is_true()   # Esc / Android back on the match screen
		assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))
		assert_bool(mc.is_paused()).is_true()
		var tick: int = mc.tick()
		await get_tree().create_timer(0.2).timeout
		assert_int(mc.tick()).is_equal(tick)
		var _r: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"resume")
		assert_bool(mc.is_paused()).is_false()
		if i == 1:   # quit
			(_root.flow.current as MatchScreen).button.pressed.emit()
			var _q: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
		else:        # match end
			_win()
			assert_bool(await _on(ScreenId.RESULTS)).is_true()
			var results: ResultsScreen = _screen() as ResultsScreen
			assert_int(results.outcome()).is_equal(ResultsMath.Outcome.VICTORY)
			assert_int(results.data.rows.size()).is_equal(2)
			assert_str(results.data.rows[0].player_name).is_equal(tr(&"ui.match.name.you"))
			results.menu_requested.emit()
		assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MAIN_MENU))
		assert_object(_root.match_flow.host).is_null()
		assert_object(_root.boot.pause_host).is_null()
		assert_float(Engine.time_scale).is_equal(1.0)
		for _f: int in 3:
			await get_tree().process_frame
		var _n: bool = nodes.push_back(get_tree().get_node_count())
	assert_int(nodes[1]).is_equal(nodes[0])
	assert_int(nodes[2]).is_equal(nodes[0])


func test_save_from_pause_then_load_and_continue_resume_the_saved_tick() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	assert_bool(await _until(func() -> bool: return _controller().tick() > 10)).is_true()
	var _p: bool = _root.flow.back()
	assert_bool((_screen() as PauseScreen).button_of(&"load").disabled).is_true()   # nothing saved yet
	(_screen() as PauseScreen).item_chosen.emit(&"save")
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.SAVE_LOAD))
	var screen: SaveLoadScreen = _screen() as SaveLoadScreen
	var saved_tick: int = _controller().tick()
	screen.button_of(&"slot2").pressed.emit()
	assert_bool(MatchSaves.has(&"slot2")).is_true()
	assert_str(screen.notice.text).is_equal(tr(&"ui.save.saved").format({"slot": screen.slot_name(&"slot2")}))
	assert_bool(_root.flow.back()).is_true()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))
	assert_bool(_root.flow.back()).is_true()
	assert_bool(await _until(func() -> bool: return _controller().tick() > saved_tick + 5)).is_true()
	screen = _slots(&"load")
	assert_bool(screen.button_of(&"slot1").disabled).is_true()
	screen.button_of(&"slot2").pressed.emit()   # first press asks: unsaved progress is lost
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.SAVE_LOAD))
	screen.button_of(&"slot2").pressed.emit()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.LOADING))
	assert_bool(await _until(func() -> bool: return _root.match_flow.stage == MatchFlow.Stage.WARM)).is_true()
	assert_int(_controller().tick()).is_equal(saved_tick + 1)
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	_p = _root.flow.back()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	var menu: MainMenuScreen = _screen() as MainMenuScreen
	menu.item_chosen.emit(MenuModel.CONTINUE)
	assert_bool(await _until(func() -> bool: return _root.match_flow.stage == MatchFlow.Stage.WARM)).is_true()
	assert_int(_controller().tick()).is_equal(saved_tick + 1)
	assert_bool(await _on(ScreenId.MATCH)).is_true()


func test_the_autosave_is_written_on_match_time_and_continue_loads_it() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	var saver: Autosave = null
	for c: Node in _root.match_flow.host.get_children():
		if c is Autosave:
			saver = c
	assert_int(saver.interval_ticks).is_equal(int(ScreenParams.param("autosave_interval_s")) * ContentDB.content_set().rules.tick_hz)
	saver.interval_ticks = 6
	assert_bool(await _until(func() -> bool: return MatchSaves.has(MatchSaves.AUTOSAVE))).is_true()
	saver.interval_ticks = 1 << 30
	assert_bool(saver.save_now()).is_true()
	var saved_tick: int = _controller().tick()
	var _p: bool = _root.flow.back()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	(_screen() as MainMenuScreen).item_chosen.emit(MenuModel.CONTINUE)
	assert_bool(await _until(func() -> bool: return _root.match_flow.stage == MatchFlow.Stage.WARM)).is_true()
	assert_int(_controller().tick()).is_equal(saved_tick + 1)


func test_a_damaged_save_says_so_and_the_running_match_goes_on() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	assert_int(MatchSaves.write(_controller(), &"slot1")).is_equal(OK)
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(MatchSaves.path(&"slot1"))
	bytes[bytes.size() - 1] = bytes[bytes.size() - 1] ^ 0xFF
	var f: FileAccess = FileAccess.open(MatchSaves.path(&"slot1"), FileAccess.WRITE)
	var _w: bool = f.store_buffer(bytes)
	f.close()
	var mc: MatchController = _controller()
	var screen: SaveLoadScreen = _slots(&"load")
	assert_bool(screen.button_of(&"slot1").disabled).is_true()
	# the file that turns bad between the list and the press is refused by the trial load
	SaveMenu.load_slot(_root.flow, screen, ContentDB.content_set(), &"slot1")
	assert_str(screen.notice.text).is_equal(tr(&"ui.save.damaged"))
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.SAVE_LOAD))
	assert_object(_controller()).is_same(mc)
	assert_bool(_root.flow.back() and _root.flow.back()).is_true()
	var tick: int = mc.tick()
	assert_bool(await _until(func() -> bool: return mc.tick() > tick)).is_true()


func test_the_menu_says_when_continue_would_load_an_older_copy() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	assert_int(MatchSaves.write(_controller(), &"slot1")).is_equal(OK)
	assert_int(MatchSaves.write(_controller(), &"slot1")).is_equal(OK)          # leaves a .bak
	_root.match_flow.leave()
	_to_menu()
	var menu: MainMenuScreen = _screen() as MainMenuScreen
	assert_str(menu.status_text()).is_equal(tr(&"ui.menu.status.continue"))
	var cut: FileAccess = FileAccess.open(MatchSaves.path(&"slot1"), FileAccess.WRITE)
	var _w: bool = cut.store_8(0)
	cut.close()
	_to_menu()
	menu = _screen() as MainMenuScreen
	assert_str(menu.status_text()).is_equal(tr(&"ui.save.older_copy"))
	menu.item_chosen.emit(MenuModel.LOAD)
	var shown: Array[Node] = _screen().find_children("*", "Label", true, false).filter(
			func(n: Node) -> bool: return (n as Label).text == tr(&"ui.save.older_copy"))
	assert_int(shown.size()).is_equal(1)


func test_failures_and_leaving_the_loading_screen_return_to_the_menu() -> void:
	_to_menu()
	assert_bool(MatchFlow.launch(_root.flow, _tiny())).is_true()
	(_screen() as LoadingScreen).leave_requested.emit()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MAIN_MENU))
	assert_object(_root.match_flow.host).is_null()
	var bad: String = MatchSaves.dir.path_join("bad.pws")
	var _m: Error = DirAccess.make_dir_recursive_absolute(MatchSaves.dir)
	var f: FileAccess = FileAccess.open(bad, FileAccess.WRITE)
	var _w: bool = f.store_string("junk")
	f.close()
	assert_bool(MatchFlow.launch(_root.flow, MatchRequest.saved(bad))).is_true()
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_str((_screen() as MainMenuScreen).status_text()).is_equal(tr(&"ui.save.damaged"))
	var _d: Error = DirAccess.remove_absolute("user://test_match_flow_bad.pws")
	# a LOADING entry without a request (a mission briefing before APP-03) does not hang
	var _b: bool = _root.flow.start(ScreenId.LOADING, {"mission": "m9"})
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()


func test_skirmish_setup_splits_the_layout_into_two_teams() -> void:
	var content: ContentSet = ContentDB.content_set()
	var s: MatchSetup = SkirmishSetup.build(content, 4, &"cradle", &"easy", 3)
	assert_int(s.slots.size()).is_equal(4)
	assert_int(s.local_slot).is_equal(0)
	assert_array(Array(s.teams())).is_equal([0, 1])
	assert_int(s.slot_of(2).team).is_equal(0)
	assert_int(s.slot_of(4).team).is_equal(1)
	assert_array(SkirmishSetup.build(content, 3, &"cradle", &"easy", 3).slots).is_empty()
	assert_array(Array(SkirmishSetup.maps())).contains_exactly(["cradle", "anvil", "rimewater"])
	assert_array(Array(SkirmishSetup.difficulties(content))).contains_exactly(["easy", "normal", "hard", "brutal"])


func test_the_export_smoke_runs_a_skirmish_and_quits_zero() -> void:
	_to_menu()
	var codes: Array[int] = []
	var smoke: SmokeRun = auto_free(SmokeRun.new()) as SmokeRun
	smoke.quit = func(code: int) -> void: codes.append(code)
	add_child(smoke)
	smoke.begin(_root.match_flow)
	assert_bool(await _until(func() -> bool: return not codes.is_empty())).is_true()
	assert_array(codes).is_equal([0])


func test_a_save_that_did_not_happen_keeps_the_old_one_and_says_so() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	assert_int(MatchSaves.write(_controller(), &"slot1")).is_equal(OK)
	var old: PackedByteArray = FileAccess.get_file_as_bytes(MatchSaves.path(&"slot1"))
	SafeFile.store = func(_f: FileAccess, _b: PackedByteArray) -> bool: return false
	var screen: SaveLoadScreen = _slots(&"save")
	screen.button_of(&"slot1").pressed.emit()
	assert_bool(screen.notice.text.is_empty()).is_true()   # a used slot asks first
	screen.button_of(&"slot1").pressed.emit()
	SafeFile.store = Callable()
	assert_str(screen.notice.text).is_equal(tr(&"ui.pause.notice.save_failed"))
	assert_bool(FileAccess.get_file_as_bytes(MatchSaves.path(&"slot1")) == old).is_true()


func test_an_ended_match_is_not_saved() -> void:
	_to_menu()
	_root.match_flow.end_delay_s = 100.0
	assert_bool(await _start_tiny()).is_true()
	_win()
	assert_bool(await _until(func() -> bool: return _root.match_flow._ending_s >= 0.0)).is_true()
	var screen: SaveLoadScreen = _slots(&"save")
	screen.button_of(&"slot1").pressed.emit()
	assert_bool(MatchSaves.has(&"slot1")).is_false()
	assert_str(screen.notice.text).is_equal(tr(&"ui.pause.notice.match_over"))


func test_back_and_pad_b_close_the_roster_before_they_pause() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	var ui: MatchUiHost = _root.match_flow.host.ui_host
	ui.open_roster()
	assert_bool(_root.flow.back()).is_true()
	assert_bool(ui.roster_panel.is_open).is_false()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	ui.open_roster()
	var pad: InputEventJoypadButton = InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_B
	pad.pressed = true
	_root.flow._unhandled_input(pad)
	assert_bool(ui.roster_panel.is_open).is_false()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	assert_bool(_root.flow.back()).is_true()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))


# --- UX-42 spectating ------------------------------------------------------------

func _spectating() -> bool:
	return _root.match_flow.host.spectator != null and _root.match_flow.host.spectator.active


func test_a_replay_opens_in_the_match_screen_and_the_viewer_jumps_between_units() -> void:
	var rig: AppReplayRig = AppReplayRig.new()
	rig.record(self, 300)
	rig.free_match()
	_root.flow.go(ScreenId.REPLAYS)
	var list: ReplaysScreen = _screen() as ReplaysScreen
	var entries: Array[Dictionary] = [{"path": AppReplayRig.PATH, "map": "tiny_test", "status": ReplayFormat.Status.OK}]
	list.enter({"entries": entries})
	list.replay_chosen.emit(0)
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	assert_bool(await _until(_spectating)).is_true()
	var spec: SpectatorHost = _root.match_flow.host.spectator
	assert_bool(spec.overlay.replay).is_true()
	assert_bool(_root.match_flow.host.controller is ReplayMatchController).is_true()
	assert_bool(_root.boot.match_replay).is_true()
	var first: int = spec.following
	assert_int(first).is_greater(0)
	spec.overlay.step_requested.emit(1)
	assert_int(spec.following).is_not_equal(first)
	spec.overlay.free_requested.emit()
	assert_int(spec.following).is_equal(0)
	spec.overlay.players_requested.emit()
	assert_bool(spec.overlay.list_open).is_true()
	assert_int(spec.overlay.rows.size()).is_equal(2)
	var _b: bool = _root.flow.back()                   # Back closes the list first
	assert_bool(spec.overlay.list_open).is_false()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	spec.overlay.player_picked.emit(1)
	assert_int(_controller().view().owner(spec.following)).is_equal(1)
	_b = _root.flow.back()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))
	for item: StringName in [&"save", &"load"]:
		assert_bool((_screen() as PauseScreen).button_of(item).disabled).is_true()
	(_screen() as PauseScreen).item_chosen.emit(&"leave")
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_bool(_root.boot.match_replay).is_false()
	assert_bool(MatchSaves.any()).is_false()
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)


func test_a_knocked_out_player_keeps_watching_without_fog_or_commands() -> void:
	var setup: MatchSetup = AppOnlineRig.setup_tiny()
	setup.map_id = &"cradle"      # tiny_test has two start slots only
	var _s: MatchSetup = setup.add(MatchSlot.make(2, 2, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var r: MatchRequest = MatchRequest.skirmish(setup)
	r.debug_commands = true
	assert_bool(MatchFlow.launch(_root.flow, r)).is_true()
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	var mc: MatchController = _controller()
	assert_bool(_spectating()).is_false()
	for id: int in mc.world().view().structures():
		if mc.world().view().team(id) == 0:
			var _c: CommandResult = mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))
	assert_bool(await _until(_spectating)).is_true()
	assert_bool(mc.spectating).is_true()
	assert_bool(_root.match_flow.host.spectator.overlay.replay).is_false()
	assert_int(mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_NO_RIGHTS)
	for id: int in mc.view().visible_ids(0):
		assert_bool(mc.view().visible_to(0, id)).is_true()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))


func test_a_damaged_replay_returns_to_the_menu_with_its_own_message() -> void:
	var path: String = "user://test_match_flow_bad_%d.pwr" % OS.get_process_id()
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _w: bool = f.store_string("junk")
	f.close()
	var _g: bool = _root.flow.go(ScreenId.REPLAYS)
	var list: ReplaysScreen = _screen() as ReplaysScreen
	list.enter({"entries": [{"path": path}]})
	list.replay_chosen.emit(0)
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_str((_screen() as MainMenuScreen)._notice).is_equal(String(MatchFlow.NOTICE_REPLAY_DAMAGED))
	var _r: Error = DirAccess.remove_absolute(path)


func _key(code: Key) -> void:
	var e: InputEventKey = InputEventKey.new()
	e.keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _pad(button: JoyButton) -> void:
	for down: bool in [true, false]:
		var e: InputEventJoypadButton = InputEventJoypadButton.new()
		e.button_index = button
		e.pressed = down
		Input.parse_input_event(e)
		Input.flush_buffered_events()


func _paused_replay() -> ReplayMatchController:
	var rig: AppReplayRig = AppReplayRig.new()
	rig.record(self, 300)
	rig.free_match()
	assert_bool(MatchFlow.launch(_root.flow, MatchRequest.replay(rig.PATH))).is_true()
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	assert_bool(await _until(_spectating)).is_true()
	return _controller() as ReplayMatchController


func test_the_overlay_leaves_pad_and_keys_to_the_menu_over_it() -> void:
	var mc: ReplayMatchController = await _paused_replay()
	var spec: SpectatorHost = _root.match_flow.host.spectator
	var _b: bool = _root.flow.back()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))
	await get_tree().process_frame
	var playing: bool = mc.playing
	var speed: float = mc.speed
	var at: float = mc.position_s()
	var held: Control = get_viewport().gui_get_focus_owner()
	assert_object(held).is_not_null()
	_key(KEY_SPACE)
	_key(KEY_L)
	_pad(JOY_BUTTON_DPAD_DOWN)
	assert_object(get_viewport().gui_get_focus_owner()).is_not_same(held)     # the menu moved
	_pad(JOY_BUTTON_DPAD_UP)
	_pad(JOY_BUTTON_DPAD_RIGHT)
	_pad(JOY_BUTTON_X)
	assert_bool(spec.overlay.list_open).is_false()
	assert_bool(mc.playing).is_equal(playing)
	assert_float(mc.speed).is_equal(speed)
	assert_float(mc.position_s()).is_equal(at)
	(_screen() as PauseScreen).button_of(&"resume").grab_focus()
	_pad(JOY_BUTTON_A)                                                        # pad A presses the button
	assert_bool(await _on(ScreenId.MATCH)).is_true()
	assert_bool(mc.playing).is_equal(playing)
	_key(KEY_SPACE)                                                           # back on the match the keys are the viewer's
	assert_bool(mc.playing).is_not_equal(playing)
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)


func test_the_player_list_keeps_space_and_the_pad_to_itself() -> void:
	var mc: ReplayMatchController = await _paused_replay()
	var spec: SpectatorHost = _root.match_flow.host.spectator
	spec.overlay.players_requested.emit()
	assert_bool(spec.overlay.list_open).is_true()
	var playing: bool = mc.playing
	var speed: float = mc.speed
	_key(KEY_SPACE)
	_pad(JOY_BUTTON_DPAD_UP)
	assert_bool(mc.playing).is_equal(playing)
	assert_float(mc.speed).is_equal(speed)
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)


func test_the_speed_keys_exist_without_brackets() -> void:
	var o: SpectatorOverlay = auto_free(SpectatorOverlay.new()) as SpectatorOverlay
	o.replay = true
	var seen: Array[int] = []
	var _c: int = o.speed_requested.connect(func(d: int) -> void: seen.append(d))
	for code: Key in [KEY_MINUS, KEY_KP_SUBTRACT, KEY_PLUS, KEY_EQUAL, KEY_KP_ADD]:
		var e: InputEventKey = InputEventKey.new()
		e.keycode = code
		e.pressed = true
		assert_bool(o.handle(e)).is_true()
	assert_array(seen).is_equal([-1, -1, 1, 1, 1])


func test_the_main_menu_loads_a_slot_without_a_match_first() -> void:
	_to_menu()
	assert_object((_screen() as MainMenuScreen).button_of(MenuModel.LOAD)).is_null()   # nothing saved yet
	assert_bool(await _start_tiny()).is_true()
	assert_int(MatchSaves.write(_controller(), &"slot2")).is_equal(OK)
	var saved_tick: int = _controller().tick()
	var _p: bool = _root.flow.back()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	(_screen() as MainMenuScreen).item_chosen.emit(MenuModel.LOAD)
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.SAVE_LOAD))
	var _b: bool = _root.flow.back()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MAIN_MENU))
	(_screen() as MainMenuScreen).item_chosen.emit(MenuModel.LOAD)
	(_screen() as SaveLoadScreen).button_of(&"slot2").pressed.emit()          # nothing to lose: one press
	assert_bool(await _until(func() -> bool: return _root.match_flow.stage == MatchFlow.Stage.WARM)).is_true()
	assert_int(_controller().tick()).is_equal(saved_tick + 1)


func test_a_continue_that_fails_after_the_probe_says_why() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	var saved: MatchSave = MatchSave.unpack(_controller().save_bytes())
	saved.world_bytes.encode_u32(4, SimSerialize.FORMAT + 1)                  # another version's world
	var _m: Error = DirAccess.make_dir_recursive_absolute(MatchSaves.dir)
	var path: String = MatchSaves.dir.path_join("other.pws")
	assert_int(SafeFile.write(path, MatchSave.pack(saved.setup, saved.tick, saved.world_bytes))).is_equal(OK)
	_root.match_flow.leave()
	assert_bool(MatchFlow.launch(_root.flow, MatchRequest.saved(path))).is_true()
	assert_bool(await _on(ScreenId.MAIN_MENU)).is_true()
	assert_str((_screen() as MainMenuScreen).status_text()).is_equal(tr(&"ui.save.incompatible"))


func test_a_watcher_sees_no_economy_and_pad_b_closes_only_the_list() -> void:
	var mc: ReplayMatchController = await _paused_replay()
	var spec: SpectatorHost = _root.match_flow.host.spectator
	var bar: CommandBar = _root.match_flow.host.command.bar
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(bar.resources.is_visible_in_tree()).is_false()
	spec.overlay.players_requested.emit()
	await get_tree().process_frame
	_pad(JOY_BUTTON_B)
	assert_bool(spec.overlay.list_open).is_false()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	await get_tree().process_frame
	_pad(JOY_BUTTON_B)                                        # nothing left to close: the match pauses
	assert_bool(await _on(ScreenId.PAUSE)).is_true()
	assert_object(mc).is_not_null()
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)


func test_pad_b_closes_the_list_before_it_drops_the_selection() -> void:
	var _mc: ReplayMatchController = await _paused_replay()
	var spec: SpectatorHost = _root.match_flow.host.spectator
	var selection: SelectionSet = _root.match_flow.host.command.selection
	await get_tree().process_frame
	selection.set_ids(PackedInt32Array([_controller().view().structures()[0]]))
	spec.overlay.players_requested.emit()
	await get_tree().process_frame
	_pad(JOY_BUTTON_B)
	assert_bool(spec.overlay.list_open).is_false()
	assert_int(selection.ids().size()).is_equal(1)
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)


func test_the_resource_bar_is_back_in_a_match_that_is_played() -> void:
	_to_menu()
	assert_bool(await _start_tiny()).is_true()
	await get_tree().process_frame
	assert_bool(_root.match_flow.host.command.bar.resources.is_visible_in_tree()).is_true()
