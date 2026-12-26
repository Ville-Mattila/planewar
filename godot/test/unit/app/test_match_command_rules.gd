extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-05: the rules of command play, against a running 1v1: who owns Esc, B and the stick; the router flags; gestures on
## focus loss and mode change; the cursor; queued orders, rally, toasts; the combat HUD; pad words and touch.

const PATH: String = "user://test_command_rules.cfg"
const SETTINGS: String = "user://test_command_rules_settings.cfg"
const WAIT_MS: int = 60000

var _root: BootRoot
var _mode: Array[Input.MouseMode] = [Input.MOUSE_MODE_VISIBLE]
var _scale: float = 1.0
var _fps: int = 0


func before_test() -> void:
	AppSavesBox.open("command_rules")
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	_mode[0] = Input.MOUSE_MODE_VISIBLE
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	var _g: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))
	var request: MatchRequest = MatchRequest.skirmish(AppOnlineRig.setup_tiny())
	request.debug_commands = true
	assert_bool(MatchFlow.launch(_root.flow, request)).is_true()
	var end: int = Time.get_ticks_msec() + WAIT_MS
	while _root.flow.current_id != ScreenId.MATCH and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	_cmd().cursor.set_mode_hook = func(m: Input.MouseMode) -> void: _mode[0] = m
	_cmd().cursor.get_mode_hook = func() -> Input.MouseMode: return _mode[0]


func after_test() -> void:
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false
	for p: String in [PATH, SETTINGS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


func _cmd() -> MatchCommandHost:
	return _root.match_flow.host.command


func _mc() -> MatchController:
	return _root.match_flow.host.controller


func _router() -> InputRouter:
	return _mc().router


func _frames(n: int = 2) -> void:
	for _i: int in n:
		await get_tree().process_frame


func _ticks(n: int = 3) -> void:
	for _i: int in n:
		_mc().tick_once()
	await _frames()


func _own(def: StringName) -> int:
	var v: SimView = _mc().view()
	var ids: PackedInt32Array = v.structures().duplicate()
	ids.append_array(v.ships())
	ids.append_array(_cmd().picker.candidates())
	for id: int in ids:
		if v.alive(id) and v.owner(id) == _mc().local_slot() and v.def_id(id) == ContentDB.def_index(def):
			return id
	return 0


func _at(id: int) -> Vector2:
	return _cmd().picker.screen_of(_cmd().picker.anchor(id))


func _ship(slot: int, def: StringName, side: float) -> int:
	var w: SimWorld = _mc().world()
	var core: Vector3 = _mc().view().pos(_own(&"core"))
	var frame: Basis = Sphere.tangent_frame(core.normalized())
	var id: int = w.spawn_placed(slot, ContentDB.def_index(def),
			(core + frame.x * side).normalized() * (core.length() + 100.0), -frame.z, 100.0, 0)
	assert_int(id).is_not_equal(0)
	return id


func _fly() -> int:
	var dart: int = _ship(_mc().local_slot(), &"dart", 200.0)
	_mc().tick_once()
	_cmd().selection.set_ids(PackedInt32Array([dart]))
	var _p: CommandResult = _mc().possess(dart)
	await _ticks()
	assert_int(_mc().possessed_id).is_equal(dart)
	return dart


func _pad_player() -> void:
	var b: InputEventJoypadButton = InputEventJoypadButton.new()
	b.button_index = JOY_BUTTON_MISC1
	b.pressed = true
	_router().route_event(b, Time.get_ticks_msec())
	b.pressed = false
	_router().route_event(b, Time.get_ticks_msec())
	assert_int(_router().input_class()).is_equal(InputClass.Kind.GAMEPAD)


func _touch_player() -> void:
	var t: InputEventScreenTouch = InputEventScreenTouch.new()
	t.position = Vector2(5.0, 5.0)
	t.pressed = true
	_router().route_event(t, Time.get_ticks_msec())
	t.pressed = false
	_router().route_event(t, Time.get_ticks_msec())
	assert_int(_router().input_class()).is_equal(InputClass.Kind.TOUCH)


func _open_roster() -> void:
	_router().intent.emit(Intents.ROSTER, {})


# --- one owner of Esc, B and the stick ---------------------------------------------------------------------------------

func test_in_flight_nothing_of_the_command_view_is_live() -> void:
	var dart: int = await _fly()
	assert_bool(_router().rts_actions.has_selection).is_false()
	assert_bool(_cmd().overlay.busy()).is_false()      # no marker or order line over the flown ship
	assert_bool(_cmd().close_top()).is_false()          # so the first Esc / Android back pauses
	assert_array(Array(_cmd().selection.ids())).contains_exactly([dart])


func test_esc_and_b_close_only_an_open_order_menu() -> void:
	var core: int = _own(&"core")
	_cmd().selection.set_ids(PackedInt32Array([_own(&"harvester")]))
	_cmd().on_intent(Intents.ORDER_MENU, {Intents.K_POS: _at(core), Intents.K_OPEN: true})
	assert_bool(_cmd().radial.is_open).is_true()
	_cmd().on_intent(Intents.DESELECT, {})
	assert_bool(_cmd().radial.is_open).is_false()
	assert_int(_cmd().selection.size()).is_equal(1)
	_cmd().on_intent(Intents.ORDER_MENU, {Intents.K_POS: _at(core), Intents.K_OPEN: true})
	assert_bool(_cmd().close_top()).is_true()           # Android back
	assert_int(_cmd().selection.size()).is_equal(1)


func test_the_order_menus_stick_neither_pans_nor_ends_follow() -> void:
	var orbit: CameraIntentDriver = _root.match_flow.host.orbit
	var harvester: int = _own(&"harvester")
	_cmd().selection.set_ids(PackedInt32Array([harvester]))
	_cmd().on_intent(Intents.ORDER_MENU, {Intents.K_POS: _at(harvester), Intents.K_OPEN: true})
	var ground: Vector3 = _cmd().radial.ground
	assert_float(ground.length()).is_greater(1.0)
	var d_f: Vector3 = orbit.controller.d_f
	_router().intent.emit(Intents.CAM_PAN_VEL, {Intents.K_VEL: Vector2(1.0, 0.0)})
	await _frames(20)
	assert_float(orbit.controller.d_f.angle_to(d_f)).is_less(0.0001)
	_cmd().radial.choose(&"follow")
	assert_bool(_cmd().follow).is_true()
	await _frames()
	_router().intent.emit(Intents.CAM_PAN_VEL, {Intents.K_VEL: Vector2(0.4, 0.0)})   # on its way back
	_router().intent.emit(Intents.CAM_PAN_VEL, {Intents.K_VEL: Vector2.ZERO})
	assert_bool(_cmd().follow).is_true()
	_router().intent.emit(Intents.CAM_PAN_VEL, {Intents.K_VEL: Vector2(1.0, 0.0)})
	assert_bool(_cmd().follow).is_false()               # a real pan ends it


func test_follow_moves_the_camera_with_the_selection() -> void:
	var far: int = _ship(_mc().local_slot(), &"harvester", 900.0)
	await _ticks()
	var orbit: CameraIntentDriver = _root.match_flow.host.orbit
	var want: Vector3 = _mc().view().pos(far).normalized()
	var before: float = orbit.controller.d_f.angle_to(want)
	_cmd().selection.set_ids(PackedInt32Array([far]))
	_cmd().on_intent(Intents.ORDER, {Intents.K_ORDER: &"follow"})
	await get_tree().create_timer(1.0).timeout
	assert_float(orbit.controller.d_f.angle_to(want)).is_less(before * 0.5)


# --- flags, MENU and gestures ------------------------------------------------------------------------------------------

func test_the_router_flags_follow_the_match() -> void:
	var flags: RtsActionMapper = _router().rts_actions
	_cmd().selection.set_ids(PackedInt32Array([_own(&"harvester")]))
	await _frames()
	assert_bool(flags.has_selection).is_true()
	assert_bool(flags.drawer_focused).is_false()
	_pad_player()
	_cmd().on_intent(Intents.DRAWER, {Intents.K_OPEN: true})
	await _frames(3)
	assert_bool(flags.drawer_focused).is_true()
	_cmd().build.arm(&"pad")
	await _frames()
	assert_bool(flags.placement_armed).is_true()
	assert_bool(flags.drawer_focused).is_false()


func test_a_mouse_players_drawer_takes_no_focus() -> void:
	_cmd().on_intent(Intents.DRAWER, {Intents.K_OPEN: true, Intents.K_INDEX: 1})
	await _frames(3)
	for child: Node in _cmd().build.drawer.get_children():
		var b: Button = child as Button
		if b != null:
			assert_int(b.focus_mode).is_equal(Control.FOCUS_NONE)


func test_the_roster_takes_the_match_to_menu_and_back() -> void:
	var roster: RosterPanel = _root.match_flow.host.ui_host.roster_panel
	_open_roster()
	await _frames()
	assert_int(_router().current_mode()).is_equal(InputRouter.Mode.MENU)
	_cmd().build.arm(&"pad")
	assert_bool(_cmd().close_top()).is_true()
	assert_bool(roster.is_open).is_false()              # the Roster first, then the ghost under it
	assert_bool(_cmd().build.is_placing()).is_true()
	await _frames()
	assert_int(_router().current_mode()).is_equal(InputRouter.Mode.RTS)


func test_focus_loss_and_a_mode_change_close_what_was_being_drawn() -> void:
	var overlay: CommandOverlay = _cmd().overlay
	overlay.box_on = true
	overlay.paint_radius = 50.0
	_cmd().radial.open(Vector2(300.0, 300.0))
	_cmd().notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_bool(overlay.box_on or overlay.paint_radius > 0.0 or _cmd().radial.is_open).is_false()
	await _frames()
	overlay.box_on = true
	_cmd().radial.open(Vector2(300.0, 300.0))
	_router().set_mode(InputRouter.Mode.PEEK)
	await _frames()
	assert_bool(overlay.box_on or _cmd().radial.is_open).is_false()


# --- the cursor --------------------------------------------------------------------------------------------------------

func test_the_cursor_is_free_on_pause_and_overlays_and_captured_again_by_a_click() -> void:
	var cursor: CommandCursor = _cmd().cursor
	_router().set_match_input_class(-1)
	await _fly()
	assert_int(_mode[0]).is_equal(Input.MOUSE_MODE_CAPTURED)
	_open_roster()
	await _frames(3)
	assert_int(_mode[0]).is_equal(Input.MOUSE_MODE_VISIBLE)
	_root.match_flow.host.ui_host.roster_panel.close()
	await _frames(3)
	cursor.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _frames()
	assert_int(_mode[0]).is_equal(Input.MOUSE_MODE_VISIBLE)
	assert_bool(cursor.needs_click).is_true()
	assert_str(_cmd().bar.hint_text(_cmd())).is_equal(tr(&"ui.cmd.capture"))
	var click: InputEventMouseButton = InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	Input.parse_input_event(click)
	await _frames(3)
	assert_int(_mode[0]).is_equal(Input.MOUSE_MODE_CAPTURED)
	_mc().set_paused(true)
	await _frames(3)
	assert_int(_mode[0]).is_equal(Input.MOUSE_MODE_VISIBLE)


# --- orders, building, news --------------------------------------------------------------------------------------------

func test_shift_queues_orders_and_a_refused_rally_is_not_remembered() -> void:
	var harvester: int = _own(&"harvester")
	_cmd().selection.set_ids(PackedInt32Array([harvester]))
	var at: Vector2 = _at(_own(&"core"))
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at + Vector2(150.0, 0.0)})
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at + Vector2(-150.0, 0.0), Intents.K_ADD: true})
	await _ticks()
	var head: OrderSpec = _mc().view().order_head(harvester)
	assert_vector(head.point).is_equal_approx(_cmd().picker.ground_at(at + Vector2(150.0, 0.0)), Vector3.ONE * 2.0)
	var yard: int = _own(&"shipyard")
	_cmd().selection.set_ids(PackedInt32Array([yard]))
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at + Vector2(150.0, 60.0)})
	assert_bool(_cmd().orders.rally.has(yard)).is_true()
	_cmd().orders.rally.clear()
	_mc().set_paused(true)
	_cmd().orders.context(PackedInt32Array([yard]), at + Vector2(150.0, 60.0), false)
	if _cmd().bar.refusals > 0:
		assert_bool(_cmd().orders.rally.has(yard)).is_false()


func test_shift_keeps_placing() -> void:
	var build: CommandBuild = _cmd().build
	build.arm(&"pad")
	await get_tree().create_timer(1.5).timeout
	var core: Vector2 = _at(_own(&"core"))
	var spot: Vector2 = Vector2.INF
	for i: int in 48:
		build.move_to(core + Vector2.from_angle(TAU * float(i) / 16.0) * (80.0 + 40.0 * float(i / 16)))
		if build.placement.is_valid():
			spot = build.cursor
			break
	assert_vector(spot).is_not_equal(Vector2.INF)
	build.confirm(spot, true)
	assert_bool(build.is_placing()).is_true()


func test_the_ui_hosts_toast_is_shown() -> void:
	_root.match_flow.host.ui_host.toast.emit("Outpost captured")
	assert_str(_cmd().bar.toast_label.text).is_equal("Outpost captured")


func test_a_refused_possession_is_said_once() -> void:
	var camera: CameraRig = _root.match_flow.host.rig
	var said: int = camera.toasts + _cmd().bar.toasts + _cmd().bar.refusals
	var _r: CommandResult = _mc().possess(_own(&"refinery"))
	await _ticks()
	assert_int(camera.toasts + _cmd().bar.toasts + _cmd().bar.refusals).is_equal(said + 1)


func test_the_combat_hud_shows_for_the_flown_ship_only() -> void:
	var combat: CommandCombatHud = _cmd().combat
	await _frames(3)
	assert_bool(combat.threat.visible or combat.sight.visible or combat.service.visible).is_false()
	await _fly()
	await get_tree().create_timer(0.6).timeout
	assert_bool(combat.threat.visible).is_true()
	assert_bool(combat.sight.visible).is_true()
	assert_object(combat.service.data).is_not_null()
	var _r: CommandResult = _mc().release()
	await _ticks()
	assert_bool(combat.sight.visible or combat.service.visible).is_false()


func test_the_pause_menus_overlay_button_toggles_the_performance_overlay() -> void:
	assert_bool(_root.flow.go(ScreenId.PAUSE, {})).is_true()
	await _frames(3)
	var button: Button = null
	for b: Node in _root.match_flow.find_children("*", "Button", true, false) + _root.find_children("*", "Button", true, false):
		if (b as Button).text == tr(&"ui.pause.item.perf"):
			button = b
	assert_object(button).is_not_null()
	var shown: bool = _root.boot.perf.visible
	button.pressed.emit()
	assert_bool(_root.boot.perf.visible).is_not_equal(shown)


# --- watching only ------------------------------------------------------------------------------------------------------

func test_the_spectating_flag_is_read_by_name() -> void:
	assert_bool(CommandContext.spectating(_mc())).is_false()
	var watcher: FakeWatcher = auto_free(FakeWatcher.new())
	assert_bool(CommandContext.spectating(watcher)).is_true()


func test_while_watching_selection_stays_and_nothing_is_offered_or_sent() -> void:
	var harvester: int = _own(&"harvester")
	_cmd().selection.set_ids(PackedInt32Array([harvester]))
	_cmd().build.arm(&"pad")
	_cmd().spectating_hook = func() -> bool: return true
	await get_tree().create_timer(0.5).timeout
	assert_int(_cmd().selection.size()).is_equal(1)
	assert_bool(_cmd().build.is_placing()).is_false()
	assert_bool(_cmd().build.handle.visible or _cmd().build.drawer.visible).is_false()
	assert_bool(_cmd().bar.possess_button.visible or _cmd().bar.orders_button.visible).is_false()
	assert_str(_cmd().bar.hint.text).is_equal("")       # the spectator overlay has its own words
	var at: Vector2 = _at(harvester)
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at + Vector2(150.0, 0.0)})
	_cmd().on_intent(Intents.ORDER_MENU, {Intents.K_POS: at, Intents.K_OPEN: true})
	_cmd().on_intent(Intents.DRAWER, {Intents.K_OPEN: true})
	_cmd().on_intent(Intents.POSSESS, {Intents.K_POS: at})
	_cmd().on_intent(Intents.GROUP_ASSIGN, {Intents.K_SLOT: 0})
	await _ticks()
	assert_int(_cmd().orders.sent).is_equal(0)
	assert_bool(_cmd().radial.is_open).is_false()
	assert_int(_mc().possessed_id).is_equal(0)
	assert_bool(_cmd().close_top()).is_true()            # Back still clears what is selected, then pauses
	assert_bool(_cmd().close_top()).is_false()


# --- pad words and touch -----------------------------------------------------------------------------------------------

func test_a_pad_player_reads_pad_words() -> void:
	_pad_player()
	_cmd().on_intent(Intents.GROUP_SELECT, {Intents.K_SLOT: 0})
	assert_str(_cmd().bar.toast_label.text).is_equal(tr(&"ui.cmd.group_empty_pad").format({"n": 1}))
	_cmd().selection.set_ids(PackedInt32Array([_own(&"harvester")]))
	await get_tree().create_timer(0.5).timeout
	assert_str(_cmd().bar.possess_button.text).is_equal(tr(&"ui.cmd.bar.possess_pad"))
	assert_str(_cmd().bar.orders_button.text).is_equal(tr(&"ui.cmd.bar.orders_pad"))
	assert_str(_cmd().bar.clear_button.text).is_equal(tr(&"ui.cmd.bar.clear_pad"))
	assert_str(_cmd().build.handle.text).is_equal(tr(&"ui.cmd.drawer.close_pad" if _cmd().build.drawer.visible else &"ui.cmd.drawer.open_pad"))
	var dart: int = await _fly()
	assert_str(_cmd().bar.toast_label.text).is_equal(tr(&"ui.cmd.flying_pad").format({"name": _cmd().selecting.entity_name(dart)}))
	assert_str(_cmd().bar.hint.text).is_equal(tr(&"ui.cmd.hint.flying_pad"))
	assert_bool(_cmd().bar.hint.is_visible_in_tree()).is_true()
	await _frames()
	assert_float(_cmd().bar.hint.position.y).is_equal(CommandBar.FLIGHT_HINT_DU)   # clear of the flight instruments


func test_a_touch_player_can_cancel_a_building_and_is_not_offered_the_ship() -> void:
	_touch_player()
	_cmd().selection.set_ids(PackedInt32Array([_own(&"harvester")]))
	_cmd().build.arm(&"pad")
	await _frames(3)
	var handle: Button = _cmd().build.handle
	assert_bool(handle.is_visible_in_tree()).is_true()
	assert_str(handle.text).is_equal(tr(&"ui.cmd.drawer.cancel"))
	handle.pressed.emit()
	assert_bool(_cmd().build.is_placing()).is_false()
	await get_tree().create_timer(0.5).timeout
	assert_bool(_cmd().bar.possess_button.visible).is_false()


class FakeWatcher extends Node:
	var spectating: bool = true
