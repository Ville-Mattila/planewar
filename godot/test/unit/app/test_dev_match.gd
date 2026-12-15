extends GdUnitTestSuite
## UX-66: the dev match entry on cradle with one bot: PRODUCE list accepted, production delivers a Dart, possess by the
## dev key / Intents.POSSESS switches the router to FLIGHT and hosts FlightInstruments, injected input moves the pose,
## release returns control_state to AUTO and hides the instruments; --hud=0, options, picking and ai_capture.

var _dev: DevMatch
var _c: ContentSet


func before_test() -> void:
	_c = Ai16Kit.content()
	_dev = auto_free(DevMatch.new()) as DevMatch
	_dev.auto_start = false
	add_child(_dev)
	var o: DevMatchOptions = DevMatchOptions.parse(PackedStringArray(["--map=cradle", "--bots=1", "--difficulty=easy", "--seed=7"]))
	var res: Result = _dev.start(o, _c)
	assert_bool(res.ok).override_failure_message(res.message).is_true()


func _ticks(n: int) -> void:
	for _i: int in n:
		_dev.controller.tick_once()


func _wait_for_dart() -> int:
	var id: int = 0
	for _i: int in 30:
		_ticks(60)
		id = _dev.nearest_own_of(&"dart")
		if id != 0:
			break
	return id


func test_options_parse_and_setup() -> void:
	var o: DevMatchOptions = DevMatchOptions.parse(PackedStringArray(["--map=cradle", "--bots=3", "--difficulty=hard", "--seed=9", "--hud=0", "--possess=dart"]))
	assert_int(o.bots).is_equal(3)
	assert_bool(o.hud).is_false()
	assert_int(o.seed_value).is_equal(9)
	var s: MatchSetup = o.to_setup()
	assert_int(s.slots.size()).is_equal(4)
	assert_int(s.slot_of(0).kind).is_equal(PlayerTable.KIND_HUMAN)
	assert_int(s.slot_of(DevMatchOptions.BOT_SLOTS[0]).team).is_equal(1)


func test_produce_list_is_accepted() -> void:
	assert_int(_dev.production.accepted).is_equal(1)   # the two Darts
	assert_int(_dev.production.spawned).is_equal(1)    # the Siege Crawler needs an Outpost: debug spawn fallback


func test_start_300_ticks_possess_fly_release() -> void:
	_ticks(300)
	var id: int = _wait_for_dart()
	assert_int(id).is_not_equal(0)
	var mc: MatchController = _dev.controller
	mc.router.intent.emit(Intents.POSSESS, {Intents.K_ENTITY: id})
	_ticks(3)
	assert_int(mc.possessed_id).is_equal(id)
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	assert_bool(_dev.chase.is_chase()).is_true()
	assert_int(mc.view().control_state(id)).is_equal(2)
	_dev.flight_hud.refresh()
	assert_bool(_dev.flight_hud.instruments.visible).is_true()
	var pos0: Vector3 = mc.view().pos(id)
	mc.router.sampler = func() -> PilotInput:
		var p: PilotInput = PilotInput.new()
		p.thrust = 1.0
		p.yaw = 1.0
		return p
	mc.apply_settings({"tier": InputClass.TIER_RAW})
	_ticks(150)   # launch hold, then flight
	assert_float(pos0.distance_to(mc.view().pos(id))).is_greater(20.0)
	assert_float(mc.render_pose(0.0).origin.distance_to(mc.view().pos(id))).is_less(100.0)   # the render pose follows the ship
	_dev.on_key(DevMatch.KEY_RELEASE)
	_ticks(3)
	assert_int(mc.possessed_id).is_equal(0)
	assert_int(mc.view().control_state(id)).is_equal(0)
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)
	_dev.flight_hud.refresh()
	assert_bool(_dev.flight_hud.instruments.visible).is_false()


func test_crawler_possess_is_ground_and_hides_instruments() -> void:
	_ticks(300)
	var id: int = 0
	for _i: int in 40:
		_ticks(60)
		id = _dev.nearest_own_of(&"siege_crawler")
		if id != 0:
			break
	assert_int(id).is_not_equal(0)
	assert_int(_dev.possess_nearest(&"siege_crawler")).is_equal(id)
	_ticks(3)
	assert_int(_dev.controller.router.current_mode()).is_equal(InputRouter.Mode.GROUND)
	_dev.flight_hud.refresh()
	assert_bool(_dev.flight_hud.instruments.visible).is_false()


func test_hud_switch_and_clean_footage_option() -> void:
	assert_bool(_dev.hud_root.visible).is_true()
	_dev.on_key(DevMatch.KEY_HUD)
	assert_bool(_dev.hud_root.visible).is_false()
	var d2: DevMatch = auto_free(DevMatch.new()) as DevMatch
	d2.auto_start = false
	add_child(d2)
	var res: Result = d2.start(DevMatchOptions.parse(PackedStringArray(["--hud=0", "--bots=0"])), _c)
	assert_bool(res.ok).is_true()
	assert_bool(d2.hud_root.visible).is_false()


func test_pick_under_ray_and_ai_capture() -> void:
	var ship: int = _wait_for_dart()
	assert_int(ship).is_not_equal(0)
	var v: SimView = _dev.controller.view()
	var from: Vector3 = v.pos(ship) + v.pos(ship).normalized() * 100.0
	assert_int(DevMatchPick.under_ray(v, from, (v.pos(ship) - from).normalized())).is_equal(ship)
	var path: String = _dev.ai_capture(ship)
	assert_str(path).is_not_empty()
	assert_bool(FileAccess.file_exists(path)).is_true()
	var parsed: Dictionary = SituationCapture.parse(FileAccess.get_file_as_string(path))
	assert_int(int(parsed.get("id", 0))).is_equal(ship)
	assert_str(_dev.ai_capture(0)).is_empty()


func test_launcher_scene_is_a_plain_mount_and_loads_the_dev_script() -> void:
	var scene: PackedScene = load("res://scenes/app/dev_match.tscn") as PackedScene
	assert_object(scene).is_not_null()
	var root: Node = auto_free(scene.instantiate()) as Node
	assert_bool(root is DevMatchLauncher).is_true()
	assert_object(load(DevMatchLauncher.DEV_SCRIPT)).is_not_null()


## UX-67: the debug-spawned Crawler stands where its 41 m Chase camera (behind it, GROUND_FRAME_K x radius) and the hull are
## outside every structure's footprint circle.
func test_the_crawler_chase_camera_is_outside_every_structure() -> void:
	var v: SimView = _dev.controller.view()
	var cid: int = 0
	for _i: int in 40:
		_ticks(60)
		cid = _dev.nearest_own_of(&"siege_crawler")
		if cid != 0:
			break
	assert_int(cid).is_not_equal(0)
	var gd: GroundUnitDef = _c.ground_units[v.def_id(cid) - DefRanges.GROUND_BASE]
	var fwd: Vector3 = -v.basis(cid).z
	var cam: Vector3 = v.pos(cid) - fwd * ChaseCameraDriver.GROUND_FRAME_K * gd.bounding_radius
	assert_bool(DevMatchProduction.clear_of_structures(v, _c, v.pos(cid), gd.bounding_radius)).is_true()
	assert_bool(DevMatchProduction.clear_of_structures(v, _c, cam, gd.bounding_radius)).is_true()
