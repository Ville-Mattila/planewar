extends GdUnitTestSuite
## UX-60: ChaseCameraDriver on a real offline MatchController: Chase tier on possess, the camera follows the possessed
## Dart's render pose with no flip, and the OrbitController gets the camera back on release.

const DT: float = 1.0 / 60.0
const MAX_UP_TURN_DEG: float = 20.0   ## per 60 fps frame; a flip would be ~180

var _mc: MatchController
var _c: ContentSet
var _cam: Camera3D
var _orbit: CameraIntentDriver
var _drv: ChaseCameraDriver


func before_test() -> void:
	_c = Ai16Kit.content()
	_mc = auto_free(MatchController.new()) as MatchController
	add_child(_mc)
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 5
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	_mc.set_physics_process(false)
	_cam = auto_free(Camera3D.new()) as Camera3D
	add_child(_cam)
	_orbit = auto_free(CameraIntentDriver.new()) as CameraIntentDriver
	_orbit.controller = OrbitController.new(Vector3(1.0, 0.0, 0.0), 1800.0)
	_orbit.camera = _cam
	_orbit.bind(_mc.router)
	_drv = auto_free(ChaseCameraDriver.new()) as ChaseCameraDriver
	_drv.bind(_mc, _orbit, _cam, _c)


func _spawn_dart() -> int:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var di: int = int(_c.entity_index[&"dart"])
	var sd: ShipDef = _c.ships[di - DefRanges.SHIP_BASE]
	var fwd: Vector3 = Vector3(0.0, 0.0, 1.0)
	var cmd: Command = CommandPayload.debug_spawn(0, di, 0, 0, dir * (Sphere.PLANET_RADIUS + 400.0), fwd * sd.v_cruise, fwd)
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == 0 and DefRanges.kind_of(_mc.view().def_id(e.a)) == DefRanges.K_SHIP:
			return e.a
	return 0


## One display frame: the match pays its tick debt, then the camera driver steps.
func _frame() -> void:
	_mc.advance(DT)
	_drv.step(DT)


func test_possess_cuts_to_chase_follows_the_dart_and_release_returns_to_orbit() -> void:
	var id: int = _spawn_dart()
	assert_int(id).is_not_equal(0)
	for i: int in 30:
		_frame()
	assert_bool(_drv.is_chase()).is_false()
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_bool(_drv.is_chase()).is_true()
	var d0: float = _drv.chase.chase_distance()
	assert_float(d0).is_greater(0.0)
	var prev_up: Vector3 = Vector3.ZERO
	for i: int in 180:
		_frame()
		var pose: Transform3D = _mc.render_pose(_mc.alpha())
		var dist: float = _cam.global_position.distance_to(pose.origin)
		assert_float(dist).override_failure_message("frame %d dist %f" % [i, dist]).is_between(1.0, d0 * 2.0)
		assert_bool(_cam.global_transform.origin.is_finite()).is_true()
		var up: Vector3 = _cam.global_transform.basis.y
		if i > 0:
			assert_float(rad_to_deg(prev_up.angle_to(up))).override_failure_message("frame %d" % i).is_less(MAX_UP_TURN_DEG)
		prev_up = up
	assert_float(_cam.fov).is_between(60.0, 90.0)
	assert_int(_mc.release().code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_bool(_drv.is_chase()).is_false()
	_frame()
	assert_vector(_cam.global_transform.origin).is_equal_approx(_orbit.controller.pose().origin, Vector3.ONE * 0.01)


func test_a_second_possess_after_release_snaps_to_the_ship_without_a_sweep() -> void:
	var id: int = _spawn_dart()
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for i: int in 30:
		_frame()
	var _r: CommandResult = _mc.release()
	_mc.tick_once()
	_frame()
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_frame()
	var pose: Transform3D = _mc.render_pose(_mc.alpha())
	assert_float(_cam.global_position.distance_to(pose.origin)).is_less(_drv.chase.chase_distance() * 2.0)


func _def_index(def: StringName) -> int:
	var v: Variant = _c.entity_index[def]
	return v


## Spawns `def` for slot 0 / team 0 at the Dart spawn point (towers and ground units: DEBUG_SPAWN) and returns its id.
func _spawn(def: StringName, kind: int) -> int:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var di: int = _def_index(def)
	var cmd: Command = CommandPayload.debug_spawn(0, di, 0, 0, dir * Sphere.PLANET_RADIUS, Vector3.ZERO, Vector3(0.0, 0.0, 1.0))
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == 0 and DefRanges.kind_of(_mc.view().def_id(e.a)) == kind:
			return e.a
	return 0


func _possess_and_follow(id: int, mode: ChaseController.Mode) -> void:
	assert_int(id).is_not_equal(0)
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_bool(_drv.is_chase()).is_true()
	assert_int(_drv.chase.mode).is_equal(mode)
	for i: int in 30:
		_frame()
	var pose: Transform3D = _mc.render_pose(_mc.alpha())
	var dist: float = _cam.global_position.distance_to(pose.origin)
	assert_bool(_cam.global_transform.origin.is_finite()).is_true()
	assert_float(dist).is_between(1.0, _drv.chase.chase_distance() * 3.0)


func test_a_ground_unit_gets_the_ground_mode_and_is_followed() -> void:
	_possess_and_follow(_spawn(&"harvester", DefRanges.K_GROUND), ChaseController.Mode.GROUND)


func test_a_tower_gets_the_turret_mode_and_is_followed() -> void:
	_possess_and_follow(_spawn(&"autocannon_turret", DefRanges.K_STRUCTURE), ChaseController.Mode.TURRET)


func test_death_of_the_possessed_entity_returns_the_camera_to_the_orbit() -> void:
	var id: int = _spawn_dart()
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for i: int in 20:
		_frame()
	assert_bool(_drv.is_chase()).is_true()
	var k: CommandResult = _mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0))
	assert_int(k.code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_frame()
	assert_bool(_mc.view().alive(id)).is_false()
	assert_bool(_drv.is_chase()).is_false()
	_frame()
	assert_vector(_cam.global_transform.origin).is_equal_approx(_orbit.controller.pose().origin, Vector3.ONE * 0.01)


func test_rebinding_does_not_double_connect_possession_changed() -> void:
	var before: int = _mc.possession_changed.get_connections().size()
	_drv.bind(_mc, _orbit, _cam, _c)
	_drv.bind(_mc, _orbit, _cam, _c)
	assert_int(_mc.possession_changed.get_connections().size()).is_equal(before)


func test_a_dart_docked_at_the_core_is_framed_as_in_open_space() -> void:
	var v: SimView = _mc.view()
	var core: int = 0
	for id: int in v.structures():
		if v.team(id) == 0 and _c.structures[v.def_id(id) - DefRanges.STRUCTURE_BASE].id == &"core":
			core = id
	var up: Vector3 = v.pos(core).normalized()
	var dart: int = _mc.world().spawn_placed(0, int(_c.entity_index[&"dart"]), v.pos(core), MatchHost.tangent(up), 0.0, core)
	_mc.tick_once()
	assert_int(_mc.possess(dart).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for i: int in 30:
		_frame()
	var ship: Vector3 = _mc.view().pos(dart)
	# 35 m chase distance plus the 7 m height: nowhere near the lift the old 73 m Core tower needed.
	assert_float(_cam.global_position.distance_to(ship)).is_less(_drv.chase.chase_distance() * 1.1)
	assert_float(rad_to_deg((-_cam.global_transform.basis.z).angle_to(ship - _cam.global_position))).is_less(20.0)
