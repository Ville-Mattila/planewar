extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-05: each part of the command layer on its own, against a running 1v1 (the end to end run is test_match_command.gd).

const PATH: String = "user://test_command_parts.cfg"
const SETTINGS: String = "user://test_command_parts_settings.cfg"
const WAIT_MS: int = 60000

var _root: BootRoot
var _said: Array[String] = []
var _scale: float = 1.0
var _fps: int = 0


func before_test() -> void:
	AppSavesBox.open("command_parts")
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	_said.clear()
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
	_cmd().cursor.set_mode_hook = func(_m: Input.MouseMode) -> void: pass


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


func _own(def: StringName) -> int:
	var v: SimView = _mc().view()
	var ids: PackedInt32Array = v.structures().duplicate()
	ids.append_array(v.ships())
	ids.append_array(_cmd().picker.candidates())
	for id: int in ids:
		if v.alive(id) and v.owner(id) == _mc().local_slot() and v.def_id(id) == ContentDB.def_index(def):
			return id
	return 0


func _note(text: String) -> void:
	_said.append(text)


func _at(id: int) -> Vector2:
	return _cmd().picker.screen_of(_cmd().picker.anchor(id))


func test_picker_finds_own_things_under_a_point_and_the_ground() -> void:
	var picker: CommandPicker = _cmd().picker
	var core: int = _own(&"core")
	assert_int(core).is_not_equal(0)
	assert_int(picker.team()).is_equal(_mc().view().team(core))
	assert_bool(picker.is_structure(core)).is_true()
	assert_array(Array(picker.candidates())).contains([core])
	assert_bool(picker.on_screen(picker.anchor(core))).is_true()
	assert_int(picker.pick(_at(core))).is_equal(core)
	assert_int(picker.pick(Vector2(-500.0, -500.0))).is_equal(0)
	assert_float(picker.screen_radius(picker.anchor(core), 20.0)).is_greater(1.0)
	assert_int(picker.device()).is_equal(PickMath.PickDevice.POINTER)
	var ground: Vector3 = picker.ground_at(get_viewport().get_visible_rect().size * 0.5)
	assert_float(ground.length()).is_greater(Sphere.PLANET_RADIUS * 0.9)
	assert_float(picker.on_terrain(ground, 3.0).length()).is_equal_approx(ground.length(), 200.0)
	assert_array(Array(picker.own_inside(func(_p: Vector2) -> bool: return true))).is_not_empty()
	assert_array(Array(picker.own_inside(func(_p: Vector2) -> bool: return false))).is_empty()


func test_selection_clicks_boxes_groups_and_says_why_not() -> void:
	var sel: CommandSelection = _cmd().selecting
	sel.say = _note
	var core: int = _own(&"core")
	sel.click(_at(core), false)
	assert_array(Array(sel.selected.ids())).is_equal([core])
	assert_str(sel.entity_name(core)).is_not_empty()
	assert_float(sel.centroid().distance_to(_mc().view().pos(core))).is_less(1.0)
	sel.assign(2)
	sel.click(Vector2(-500.0, -500.0), false)
	assert_int(sel.selected.size()).is_equal(0)
	sel.recall(2, true)
	assert_array(Array(sel.selected.ids())).is_equal([core])
	sel.recall(7, false)
	assert_str(_said.back()).is_equal(tr(&"ui.cmd.group_empty").format({"n": 8}))
	var all: Rect2 = get_viewport().get_visible_rect()
	sel.selected.clear()
	sel.box(all, false, true)
	assert_bool(_cmd().overlay.box_on).is_true()
	sel.box(all, false, false)
	assert_int(sel.selected.size()).is_greater(0)
	sel.selected.clear()
	sel.paint(all.get_center(), all.size.x, true)
	assert_float(_cmd().overlay.paint_radius).is_greater(0.0)
	sel.paint(all.get_center(), all.size.x, false)
	sel.same(_at(core), all)
	assert_array(Array(sel.selected.ids())).contains([core])


func test_orders_become_commands_and_refusals_have_words() -> void:
	var orders: CommandOrders = _cmd().orders
	orders.say = _note
	var shipyard: int = _own(&"shipyard")
	var harvester: int = _own(&"harvester")
	assert_str(String(CommandOrders.def_name(_mc().view().def_id(shipyard)))).is_equal("shipyard")
	assert_str(String(orders.class_key(harvester))).is_not_empty()
	var centre: Vector2 = get_viewport().get_visible_rect().size * Vector2(0.4, 0.6)
	var sent: int = orders.sent
	assert_bool(orders.context(PackedInt32Array([shipyard]), centre, false)).is_true()
	assert_bool(orders.rally.has(shipyard)).is_true()
	assert_bool(orders.context(PackedInt32Array([harvester]), centre, true)).is_true()
	assert_int(orders.sent).is_greater(sent)
	var target: OrderResolver.Target = orders.classify(0, _cmd().picker.ground_at(centre))
	assert_array([OrderResolver.Target.GROUND, OrderResolver.Target.ORE_FIELD]).contains([target])
	var _h: bool = orders.hold(PackedInt32Array([harvester]))
	var _r: bool = orders.return_home(PackedInt32Array([harvester]))
	for code: int in CommandResult.Code.size():
		if code == CommandResult.Code.ACCEPTED:
			continue
		var line: String = CommandOrders.refusal(code as CommandResult.Code)
		assert_bool(line.is_empty() or line.begins_with("ui.")).override_failure_message("no words for %d" % code).is_false()


func test_context_reads_the_stock_of_the_local_player() -> void:
	var ctx: DrawerContext = CommandContext.from_view(_mc().view(), _mc().local_slot())
	assert_object(ctx).is_not_null()
	assert_bool(ctx.eliminated).is_false()


func test_order_menu_offers_four_and_picks_by_point_or_stick() -> void:
	var radial: CommandRadial = _cmd().radial
	var got: Array[StringName] = []
	ScreenKit.on(radial.chosen, func(item: StringName) -> void: got.append(item))
	radial.open(Vector2(600.0, 400.0))
	assert_bool(radial.is_open).is_true()
	await get_tree().process_frame
	for item: StringName in CommandRadial.ITEMS:
		assert_object(radial.button_of(item)).is_not_null()
	assert_str(String(radial.item_at(radial.button_of(&"hold").get_global_rect().get_center()))).is_equal("hold")
	assert_str(String(radial.item_at(radial.at, Vector2(0.0, -1.0)))).is_equal("move")
	assert_str(String(radial.item_at(Vector2.ZERO))).is_empty()
	radial.choose(&"follow")
	assert_array(got).contains([&"follow"])
	assert_bool(radial.is_open).is_false()
	radial.open(Vector2(600.0, 400.0))
	radial.close()
	assert_bool(radial.is_open).is_false()


func test_build_arms_cancels_and_explains_a_bad_spot() -> void:
	var build: CommandBuild = _cmd().build
	build.say = _note
	build.on_drawer({Intents.K_INDEX: 1})
	assert_bool(build.drawer.units_tab).is_true()
	build.on_drawer({Intents.K_INDEX: 0})
	assert_bool(build.drawer.units_tab).is_false()
	build.on_drawer({Intents.K_STEPS: 1})
	assert_bool(build.drawer.units_tab).is_true()
	build.toggle()
	build.toggle()
	build.arm(&"autocannon_turret")
	assert_bool(build.is_placing()).is_true()
	await get_tree().create_timer(1.5).timeout
	assert_int(build.placement.machine.state).is_equal(PlacementMachine.State.POSITIONING)
	build.move_to(_at(_own(&"core")))
	build.rotate_by(1)
	assert_str(build.reason_line()).is_not_empty()
	var told: int = _cmd().bar.refusals
	build.confirm(_at(_own(&"core")), false)
	assert_int(_cmd().bar.refusals).is_equal(told + 1)   # a click on a bad spot says why
	assert_float(build.focus_point().length()).is_greater(Sphere.PLANET_RADIUS * 0.9)
	assert_bool(build.has_focus()).is_false()
	build.release_focus()
	build.cancel()
	assert_bool(build.is_placing()).is_false()
	var _b: bool = build.back()


func test_bar_overlay_cursor_and_combat_hud() -> void:
	var cmd: MatchCommandHost = _cmd()
	cmd.bar.say("hello")
	assert_str(cmd.bar.toast_label.text).is_equal("hello")
	cmd.bar.set_hint("hint")
	assert_str(cmd.bar.hint.text).is_equal("hint")
	cmd.bar.set_selection("Dart", true)
	assert_bool(cmd.bar.possess_button.is_visible_in_tree()).is_true()
	cmd.bar.set_selection("", false)
	assert_bool(cmd.bar.panel.visible).is_false()
	cmd.bar.set_resources(_mc().view(), cmd.picker.team(), _mc().local_slot())
	assert_str(cmd.bar.resources.text).contains("800")
	cmd.bar.refresh(cmd)
	assert_str(cmd.bar.hint_text(cmd)).is_equal(tr(&"ui.cmd.hint.idle"))
	cmd.bar.set_command_shown(false)
	assert_bool(cmd.bar.hint.is_visible_in_tree()).is_true()    # the flight hint stays
	cmd.bar.set_command_shown(true)
	assert_bool(cmd.overlay.busy()).is_false()
	cmd.overlay.ping(_mc().view().pos(_own(&"core")))
	assert_int(cmd.overlay.ping_count()).is_equal(1)
	assert_bool(cmd.overlay.busy()).is_true()
	var modes: Array[Input.MouseMode] = []
	cmd.cursor.set_mode_hook = func(m: Input.MouseMode) -> void: modes.append(m)
	cmd.cursor.refresh()
	assert_bool(cmd.cursor.want).is_false()   # RTS keeps the pointer free
	assert_int(cmd.combat.ship()).is_equal(0)


func test_intents_ping_follow_groups_and_back() -> void:
	var cmd: MatchCommandHost = _cmd()
	assert_bool(cmd.commanding()).is_true()
	var core: int = _own(&"core")
	cmd.selection.set_ids(PackedInt32Array([core]))
	cmd.say("line")
	cmd.on_intent(Intents.ORDER, {Intents.K_ORDER: &"follow"})
	assert_bool(cmd.follow).is_true()
	cmd.on_intent(Intents.CAM_PAN_GRAB, {})
	assert_bool(cmd.follow).is_false()
	cmd.on_intent(Intents.PING, {Intents.K_POS: get_viewport().get_visible_rect().size * 0.5})
	assert_int(cmd.overlay.ping_count()).is_equal(1)
	cmd.on_intent(Intents.GROUP_ASSIGN, {Intents.K_SLOT: 0})
	cmd.on_intent(Intents.DESELECT, {})
	cmd.on_intent(Intents.GROUP_SELECT, {Intents.K_SLOT: 0})
	assert_int(cmd.selection.size()).is_equal(1)
	cmd.on_intent(Intents.JUMP_ALERT, {Intents.K_INDEX: -1})
	assert_bool(cmd.overlay_open()).is_false()
	assert_bool(cmd.close_top()).is_true()     # the selection
	assert_int(cmd.selection.size()).is_equal(0)
	assert_bool(cmd.close_top()).is_false()
	var paused: Array[bool] = [false]
	ScreenKit.on(cmd.pause_requested, func() -> void: paused[0] = true)
	cmd.on_intent(Intents.BACK, {})
	assert_bool(paused[0]).is_true()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.PAUSE))
	var screen: ScreenHost = _root.flow.current as ScreenHost
	var texts: Array[String] = []
	for b: Node in screen.find_children("*", "Button", true, false):
		texts.append((b as Button).text)
	assert_array(texts).contains([tr(&"ui.pause.item.perf")])   # TA-32: the keyboard-free toggle
	var shown: bool = _root.boot.perf.visible
	_root.boot.perf.toggle()
	assert_bool(_root.boot.perf.visible).is_not_equal(shown)


func test_a_right_click_on_an_enemy_attacks_it() -> void:
	var w: SimWorld = _mc().world()
	var core: Vector3 = _mc().view().pos(_own(&"core"))
	var frame: Basis = Sphere.tangent_frame(core.normalized())
	var dart: int = w.spawn_placed(_mc().local_slot(), ContentDB.def_index(&"dart"),
			(core + frame.x * 200.0).normalized() * (core.length() + 100.0), -frame.z, 100.0, 0)
	var raider: int = w.spawn_placed(1, ContentDB.def_index(&"dart"),
			(core - frame.x * 200.0).normalized() * (core.length() + 100.0), -frame.z, 100.0, 0)
	assert_int(dart).is_not_equal(0)
	assert_int(raider).is_not_equal(0)
	for _i: int in 3:
		_mc().tick_once()
	_cmd().selection.set_ids(PackedInt32Array([dart]))
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: _at(raider)})
	_mc().tick_once()
	var head: OrderSpec = _mc().view().order_head(dart)
	assert_object(head).is_not_null()
	assert_int(head.kind).is_equal(OrderSpec.Kind.ATTACK)


func test_a_mission_controller_names_what_may_be_built() -> void:
	assert_array(Array(CommandContext.allowed_defs_of(_mc()))).is_empty()   # a skirmish: everything
	var def: MissionDef = MissionDef.new()
	def.rules = {"allowed_defs": ["pad", "dart"]}
	var session: FakeSession = FakeSession.new()
	session.def = def
	var mc: FakeMissionController = auto_free(FakeMissionController.new())
	mc.mission = session
	assert_array(Array(CommandContext.allowed_defs_of(mc))).contains_exactly(["pad", "dart"])
	def.rules = {"allowed_defs": null}
	assert_array(Array(CommandContext.allowed_defs_of(mc))).is_empty()


func test_release_leaves_a_free_cursor_in_the_rts_view_whoever_else_wrote_the_mode() -> void:
	var cursor: CommandCursor = _cmd().cursor
	var real: Array[Input.MouseMode] = [Input.MOUSE_MODE_VISIBLE]
	cursor.set_mode_hook = func(m: Input.MouseMode) -> void: real[0] = m
	cursor.get_mode_hook = func() -> Input.MouseMode: return real[0]
	var w: SimWorld = _mc().world()
	var core: Vector3 = _mc().view().pos(_own(&"core"))
	var frame: Basis = Sphere.tangent_frame(core.normalized())
	var dart: int = w.spawn_placed(_mc().local_slot(), ContentDB.def_index(&"dart"),
			(core + frame.x * 200.0).normalized() * (core.length() + 100.0), -frame.z, 100.0, 0)
	_mc().tick_once()
	_mc().router.set_match_input_class(-1)
	var _p: CommandResult = _mc().possess(dart)
	for _i: int in 3:
		_mc().tick_once()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_int(real[0]).is_equal(Input.MOUSE_MODE_CAPTURED)
	real[0] = Input.MOUSE_MODE_VISIBLE      # somebody else frees it mid-flight: the state wins
	await get_tree().process_frame
	assert_int(real[0]).is_equal(Input.MOUSE_MODE_CAPTURED)
	var _r: CommandResult = _mc().release()
	for _i: int in 3:
		_mc().tick_once()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_int(_mc().router.current_mode()).is_equal(InputRouter.Mode.RTS)
	assert_int(real[0]).is_equal(Input.MOUSE_MODE_VISIBLE)
	real[0] = Input.MOUSE_MODE_CAPTURED     # a late "restore what was before": undone the next frame
	await get_tree().process_frame
	await get_tree().process_frame
	assert_int(real[0]).is_equal(Input.MOUSE_MODE_VISIBLE)


func test_a_mission_keeps_the_right_edge_for_its_panel_and_names_its_skip() -> void:
	assert_object(CommandContext.mission_of(_mc())).is_null()
	assert_float(CommandContext.side_reserve_du(_mc())).is_equal(0.0)
	assert_bool(CommandContext.skip_offered(_mc())).is_false()
	var mc: FakeMissionController = auto_free(FakeMissionController.new())
	mc.mission = FakeSession.new()
	assert_object(CommandContext.mission_of(mc)).is_not_null()
	assert_float(CommandContext.side_reserve_du(mc)).is_equal(ScreenParams.param("mission_panel_w_du"))
	assert_bool(CommandContext.skip_offered(mc)).is_false()


class FakeSession extends RefCounted:
	var def: MissionDef = null


class FakeMissionController extends Node:
	var mission: FakeSession = null

