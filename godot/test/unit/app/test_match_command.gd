extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-05 end to end: main menu -> 1v1 skirmish, build a tower, produce a Dart, possess it, fly, release it (key and pad),
## order it, and the built tower fires. Every player action is a real input event.

const PATH: String = "user://test_command.cfg"
const SETTINGS: String = "user://test_command_settings.cfg"
const WAIT_MS: int = 30000
const TICKS_MAX: int = 3000

var _root: BootRoot
var _rig: AppCommandRig
var _scale: float = 1.0
var _fps: int = 0


func before_test() -> void:
	AppSavesBox.open("command")
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	_rig = AppCommandRig.new(get_tree(), _root)
	var _g: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))


func after_test() -> void:
	for code: Key in [KEY_W] as Array[Key]:
		_rig.key(code, false)
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	App.offline_match = false
	for p: String in [PATH, SETTINGS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


## Frames run unthrottled headless, so the guard is wall time.
func _until(cond: Callable, wait_ms: int = WAIT_MS) -> bool:
	var end: int = Time.get_ticks_msec() + wait_ms
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


## Advances the sim without waiting real time until `cond`.
func _sim(cond: Callable) -> bool:
	for i: int in TICKS_MAX:
		if cond.call():
			return true
		_mc().tick_once()
		if i % 30 == 0:
			await get_tree().process_frame
	return false


func _mc() -> MatchController:
	return _root.match_flow.host.controller


func _cmd() -> MatchCommandHost:
	return _root.match_flow.host.command


func _def(id: StringName) -> int:
	return ContentDB.def_index(id)


func _own(def: StringName) -> int:
	var v: SimView = _mc().view()
	var ids: PackedInt32Array = v.structures().duplicate()
	ids.append_array(v.ships())
	for id: int in ids:
		if v.alive(id) and v.owner(id) == _mc().local_slot() and v.def_id(id) == _def(def):
			return id
	return 0


func _moving(id: int) -> bool:
	var o: OrderSpec = _mc().view().order_head(id)
	return o != null and o.kind == OrderSpec.Kind.MOVE


func _fired(tower: int, ammo: int, raider: int) -> bool:
	var v: SimView = _mc().view()
	return v.ammo(tower) < ammo or not v.alive(raider) or v.hp01(raider) < 1.0


func _screen_of(id: int) -> Vector2:
	return _cmd().picker.screen_of(_cmd().picker.anchor(id))


func _start_from_menu() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var host: Node = _root.flow.current
	var skirmish: Button = AppCommandRig.find_button(host, tr(&"ui.menu.item.skirmish"))
	assert_object(skirmish).is_not_null()
	await _rig.click(AppCommandRig.centre(skirmish))
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.SETUP_SKIRMISH)).is_true()
	var setup: SetupScreen = (_root.flow.current as ScreenHost).inner as SetupScreen
	await get_tree().process_frame
	await _rig.click(AppCommandRig.centre(setup.start_button()))
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	await get_tree().process_frame


func _tile(def: StringName) -> DrawerTile:
	for t: DrawerTile in _cmd().build.drawer.tile_nodes():
		if t.info != null and t.info.id == def and t.is_visible_in_tree():
			return t
	return null


## Clicks ground around the screen centre until the ghost is valid; returns the point.
func _valid_spot() -> Vector2:
	var size: Vector2 = get_viewport().get_visible_rect().size
	for r: float in [120.0, 180.0, 240.0, 60.0, 300.0, 360.0]:
		for i: int in 16:
			var at: Vector2 = size * 0.5 + Vector2.from_angle(TAU * float(i) / 16.0) * r
			_rig.motion(at)
			if _cmd().build.placement.is_valid():
				return at
	return Vector2.INF


func test_menu_to_building_producing_flying_releasing_ordering_and_a_tower_that_fires() -> void:
	await _start_from_menu()
	var cmd: MatchCommandHost = _cmd()
	var mc: MatchController = _mc()
	cmd.cursor.set_mode_hook = func(_m: Input.MouseMode) -> void: pass
	await get_tree().create_timer(0.3).timeout
	assert_bool(cmd.build.drawer.is_visible_in_tree()).is_true()
	assert_str(cmd.bar.resources.text).contains("800")
	# build a tower through the drawer
	var tile: DrawerTile = _tile(&"autocannon_turret")
	assert_object(tile).is_not_null()
	await _rig.click(AppCommandRig.centre(tile))
	assert_bool(cmd.build.is_placing()).is_true()
	assert_bool(await _until(func() -> bool: return cmd.build.placement.machine.state == PlacementMachine.State.POSITIONING)).is_true()
	await get_tree().create_timer(0.6).timeout
	var spot: Vector2 = _valid_spot()
	assert_bool(spot != Vector2.INF).override_failure_message("no valid ghost: %s" % cmd.build.reason_line()).is_true()
	await _rig.click(spot)
	assert_bool(await _sim(func() -> bool: return _own(&"autocannon_turret") != 0)).is_true()
	var tower: int = _own(&"autocannon_turret")
	assert_bool(cmd.build.is_placing()).is_false()
	assert_bool(await _sim(func() -> bool: return (mc.view().flags(tower) & EntityStore.F_BUILDING) == 0)).is_true()
	# produce a Dart: N shows the UNITS tab
	await _rig.tap(KEY_N)
	assert_bool(cmd.build.drawer.units_tab).is_true()
	await get_tree().create_timer(0.3).timeout
	var dart_tile: DrawerTile = _tile(&"dart")
	assert_object(dart_tile).is_not_null()
	await _rig.click(AppCommandRig.centre(dart_tile))
	assert_bool(await _sim(func() -> bool: return _own(&"dart") != 0)).is_true()
	var dart: int = _own(&"dart")
	# home the camera, click the Dart, take control with R
	await _rig.tap(KEY_H)
	await get_tree().create_timer(1.0).timeout
	await _rig.click(_screen_of(dart))
	assert_array(Array(cmd.selection.ids())).contains([dart])
	await _rig.tap(KEY_R)
	assert_bool(await _until(func() -> bool: return mc.possessed_id == dart)).is_true()
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	assert_bool(cmd.cursor.want).is_true()
	assert_bool(cmd.build.drawer.visible).is_false()
	# fly: hold W
	var start: Vector3 = mc.view().pos(dart)
	_rig.key(KEY_W, true)
	assert_bool(await _sim(func() -> bool: return mc.view().pos(dart).distance_to(start) > 100.0)).is_true()
	_rig.key(KEY_W, false)
	# R releases it
	await _rig.tap(KEY_R)
	assert_bool(await _sim(func() -> bool: return mc.possessed_id == 0)).is_true()
	assert_int(mc.view().possessor(dart)).is_equal(-1)
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)
	await get_tree().process_frame
	assert_bool(cmd.cursor.want).is_false()
	assert_array(Array(cmd.selection.ids())).contains([dart])
	# take it again and release it with the pad (D-pad down)
	await get_tree().create_timer(1.5).timeout
	await _rig.tap(KEY_R)
	assert_bool(await _until(func() -> bool: return mc.possessed_id == dart)).is_true()
	await _rig.pad_tap(JOY_BUTTON_DPAD_DOWN)
	assert_bool(await _sim(func() -> bool: return mc.possessed_id == 0)).is_true()
	# order it to a point with the right button
	await get_tree().create_timer(1.5).timeout
	assert_array(Array(cmd.selection.ids())).contains([dart])
	var size: Vector2 = get_viewport().get_visible_rect().size
	await _rig.click(size * Vector2(0.35, 0.55), MOUSE_BUTTON_RIGHT)
	assert_bool(await _sim(_moving.bind(dart))).is_true()
	# the built tower fires at a raider (test setup: the raider is placed, not ordered)
	var ammo: int = mc.view().ammo(tower)
	var up: Vector3 = mc.view().pos(tower).normalized()
	var enemy: int = 2
	var at: Vector3 = (mc.view().pos(tower) + Sphere.tangent_frame(up).x * 250.0).normalized() * Sphere.PLANET_RADIUS
	var raider: int = mc.world().spawn_placed(enemy, _def(&"dart"), at, -Sphere.tangent_frame(up).x, 120.0, 0)
	assert_int(raider).is_not_equal(0)
	assert_bool(await _sim(_fired.bind(tower, ammo, raider))).is_true()


## Moves the menu focus with the D-pad until the focused button reads `text`.
func _pad_focus(text: String) -> bool:
	for dir: JoyButton in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP] as Array[JoyButton]:
		for _i: int in 12:
			var b: Button = get_viewport().gui_get_focus_owner() as Button
			if b != null and b.text == text:
				return true
			await _rig.pad_tap(dir)
	return false


func test_gamepad_only_menu_to_skirmish_pause_resume_and_quit() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(await _pad_focus(tr(&"ui.menu.item.skirmish"))).is_true()
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.SETUP_SKIRMISH)).is_true()
	await get_tree().process_frame
	assert_bool(await _pad_focus(tr(&"ui.setup.start"))).is_true()
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	await get_tree().create_timer(0.3).timeout
	await _rig.pad_tap(JOY_BUTTON_START)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.PAUSE)).is_true()
	assert_bool(_mc().is_paused()).is_true()
	await get_tree().process_frame
	# B leaves the pause menu, once
	await get_tree().process_frame
	await _rig.pad_tap(JOY_BUTTON_B)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	await get_tree().process_frame
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	# pause again and resume with A on the focused Resume
	await _rig.pad_tap(JOY_BUTTON_START)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.PAUSE)).is_true()
	await get_tree().process_frame
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	await _rig.pad_tap(JOY_BUTTON_START)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.PAUSE)).is_true()
	await get_tree().process_frame
	assert_bool(await _pad_focus(tr(&"ui.pause.item.leave"))).is_true()
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id != ScreenId.PAUSE, 5000)).is_true()


## In the match by pad alone: the reticle selects, LB focuses the drawer, A arms a structure, A / B place or cancel.
func test_gamepad_selects_at_the_reticle_and_arms_a_building_from_the_drawer() -> void:
	await _start_from_menu()
	var cmd: MatchCommandHost = _cmd()
	await get_tree().create_timer(0.5).timeout
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_int(cmd.selection.size()).is_equal(1)   # the Core lies under the reticle after the start
	await _rig.pad_tap(JOY_BUTTON_B)
	assert_int(cmd.selection.size()).is_equal(0)
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	await _rig.pad_tap(JOY_BUTTON_LEFT_SHOULDER)
	assert_bool(await _until(cmd.build.has_focus, 3000)).is_true()
	for i: int in 12:
		var t: DrawerTile = get_viewport().gui_get_focus_owner() as DrawerTile
		if t != null and t.info != null and t.info.id == &"autocannon_turret":
			break
		await _rig.pad_tap(JOY_BUTTON_DPAD_DOWN if i % 2 == 0 else JOY_BUTTON_DPAD_RIGHT)
	await _rig.pad_tap(JOY_BUTTON_A)
	assert_bool(cmd.build.is_placing()).is_true()
	await _rig.pad_tap(JOY_BUTTON_B)
	assert_bool(cmd.build.is_placing()).is_false()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
