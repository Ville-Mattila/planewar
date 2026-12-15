extends GdUnitTestSuite
## UX-67: CameraRig on a real offline MatchController: possess -> release plays the 06 s5.4 moves through the rig, a rejected
## possess plays the POSSESS back (kind checked first) with the reason toast once, the Tactical <-> Commander snap, the death
## cam from the last Chase pose and its hand-back to the orbit view, near / far every frame, reduced motion, ground framing.

const DT: float = 1.0 / 60.0
const SLACK_FRAMES: int = 1          ## 06 s5.4 durations "within one 60 fps frame"

var _mc: MatchController
var _c: ContentSet
var _cam: Camera3D
var _orbit: CameraIntentDriver
var _rig: CameraRig
var _toasts: PackedStringArray = PackedStringArray()


func before_test() -> void:
	_c = Ai16Kit.content()
	_mc = auto_free(MatchController.new()) as MatchController
	add_child(_mc)
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 5
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(1, 0, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var _d: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	_mc.set_physics_process(false)
	_cam = auto_free(Camera3D.new()) as Camera3D
	add_child(_cam)
	_orbit = auto_free(CameraIntentDriver.new()) as CameraIntentDriver
	_orbit.controller = OrbitController.new(Vector3(1.0, 0.0, 0.0), 1800.0)
	_orbit.camera = _cam
	_orbit.bind(_mc.router)
	_rig = auto_free(CameraRig.new()) as CameraRig
	add_child(_rig)
	_rig.bind(_mc, _orbit, _cam, _c)
	_toasts = PackedStringArray()
	var _t: int = _rig.reason_toast.connect(func(t: String) -> void: _toasts.append(t))


func _spawn(def: StringName, owner: int, team: int, alt: float) -> int:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var di: int = int(_c.entity_index[def])
	var kind: int = DefRanges.kind_of(di)
	var v: Vector3 = Vector3.ZERO
	if kind == DefRanges.K_SHIP:
		var sd: ShipDef = _c.ships[di - DefRanges.SHIP_BASE]
		v = Vector3(0.0, 0.0, 1.0) * sd.v_cruise
	var cmd: Command = CommandPayload.debug_spawn(0, di, owner, team, dir * (Sphere.PLANET_RADIUS + alt), v, Vector3(0.0, 0.0, 1.0))
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == team and DefRanges.kind_of(_mc.view().def_id(e.a)) == kind:
			return e.a
	return 0


func _dart() -> int:
	return _spawn(&"dart", 0, 0, 400.0)


func _frame() -> void:
	_mc.advance(DT)
	_rig.step(DT)


func _frames(n: int) -> void:
	for i: int in n:
		_frame()


## Frames until the active move ends (bounded); returns how many it took.
func _play() -> int:
	var n: int = 0
	while _rig.is_moving() and n < 240:
		_frame()
		n += 1
	return n


func _frames_for(seconds: float) -> int:
	return roundi(seconds / DT)


func _possess(id: int) -> void:
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()


func test_possess_then_release_plays_both_moves_at_the_06_durations() -> void:
	var id: int = _dart()
	assert_int(id).is_not_equal(0)
	_frames(30)
	assert_int(_rig.tier).is_equal(CameraRig.Tier.TACTICAL)
	_possess(id)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.POSSESS)
	assert_int(_rig.tier).is_equal(CameraRig.Tier.CHASE)
	var n: int = _play()
	assert_int(absi(n - _frames_for(_rig.player.duration_for(TransitionPlayer.Kind.POSSESS, 0.0)))).is_less_equal(SLACK_FRAMES)
	assert_int(absi(n - _frames_for(0.5))).is_less_equal(SLACK_FRAMES)
	_frames(30)
	assert_bool(_rig.driver.is_chase()).is_true()
	assert_bool(_rig.camera.global_position.distance_to(_mc.render_pose(_mc.alpha()).origin) < _rig.driver.chase.chase_distance() * 2.0).is_true()
	var _r: CommandResult = _mc.release()
	_mc.tick_once()
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.RELEASE)
	assert_int(_rig.tier).is_not_equal(CameraRig.Tier.CHASE)
	var m: int = _play()
	assert_int(absi(m - _frames_for(0.6))).is_less_equal(SLACK_FRAMES)
	assert_bool(_rig.driver.is_chase()).is_false()
	_frame()
	assert_vector(_cam.global_position).is_equal_approx(_orbit.controller.pose().origin, Vector3.ONE * 0.05)


func test_endpoints_are_continuous_through_the_possess_move() -> void:
	var id: int = _dart()
	_frames(30)
	var from: Vector3 = _cam.global_position
	_possess(id)
	_frame()
	assert_float(_cam.global_position.distance_to(from)).is_less(50.0)   # starts on the orbit pose, no jump
	var prev_near: float = _cam.near
	for i: int in 60:
		_frame()
		assert_float(_cam.near / maxf(prev_near, 1e-6)).is_between(0.8, 1.25)
		prev_near = _cam.near


func test_near_far_come_from_the_policy_every_frame() -> void:
	var id: int = _dart()
	_frames(30)
	var agl: float = _cam.global_position.length() - Sphere.PLANET_RADIUS - _mc.terrain().height_at(_cam.global_position.normalized())
	var want: Vector2 = _rig.near_far.planes(CameraRig.Tier.TACTICAL, agl)
	assert_float(_cam.near).is_equal_approx(want.x, 0.01)
	assert_float(_cam.far).is_equal(want.y)
	_possess(id)
	_play()
	_frames(30)
	assert_float(_cam.near).is_between(0.3, 20.0)
	assert_float(_cam.far).is_equal(_rig.near_far.far_m)


func test_a_rejected_possess_reverses_the_move_and_raises_the_toast_once() -> void:
	var other: int = _spawn(&"dart", 1, 0, 400.0)
	assert_int(_mc.world().apply_command(Command.possess(1, other)).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_rig.names = {1: "Aino"}
	_frames(30)
	var r: CommandResult = _mc.possess(other)
	assert_int(r.code).is_equal(CommandResult.Code.REJECTED_ALREADY_POSSESSED)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.REVERSE)
	assert_int(_toasts.size()).is_equal(1)
	assert_int(_rig.toasts).is_equal(1)
	assert_str(_toasts[0]).contains("Aino")
	_play()
	_frame()
	assert_int(_toasts.size()).is_equal(1)
	assert_bool(_rig.driver.is_chase()).is_false()
	assert_int(_rig.tier).is_not_equal(CameraRig.Tier.CHASE)
	assert_vector(_cam.global_position).is_equal_approx(_orbit.controller.pose().origin, Vector3.ONE * 0.05)
	assert_int(_mc.possessed_id).is_equal(0)


func test_a_rejection_after_some_frames_reverses_in_the_time_the_move_had_run() -> void:
	var id: int = _dart()
	_frames(30)
	_rig.on_possess_requested(id)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.POSSESS)
	_frames(15)
	var res: CommandResult = CommandResult.new()
	res.code = CommandResult.Code.REJECTED_NOT_OWNER
	_rig.on_possess_rejected(id, res)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.REVERSE)
	assert_int(absi(_play() - 15)).is_less_equal(SLACK_FRAMES)
	assert_int(_toasts.size()).is_equal(1)
	assert_str(_toasts[0]).is_equal(tr(CameraRig.TOAST_DENIED))


func test_a_rejection_never_reverses_a_move_that_is_not_a_possess() -> void:
	var id: int = _dart()
	_frames(30)
	_orbit.on_intent(Intents.CAM_TIER_TOGGLE, {})
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.SNAP)
	_frames(5)
	var res: CommandResult = CommandResult.new()
	res.code = CommandResult.Code.REJECTED_NOT_OWNER
	_rig.on_possess_rejected(id, res)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.SNAP)
	assert_int(_toasts.size()).is_equal(1)   # the reason still shows


func test_tier_toggle_plays_the_snap_between_tactical_and_commander() -> void:
	_frames(10)
	assert_int(_rig.tier).is_equal(CameraRig.Tier.TACTICAL)
	_orbit.on_intent(Intents.CAM_TIER_TOGGLE, {})
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.SNAP)
	assert_int(_rig.tier).is_equal(CameraRig.Tier.COMMANDER)
	assert_int(absi(_play() - _frames_for(0.35))).is_less_equal(SLACK_FRAMES)
	_orbit.on_intent(Intents.CAM_TIER_TOGGLE, {})
	assert_int(_rig.tier).is_equal(CameraRig.Tier.TACTICAL)


func test_death_runs_the_death_cam_from_the_last_chase_pose_then_hands_back_to_the_orbit() -> void:
	var id: int = _dart()
	_frames(30)
	_possess(id)
	_play()
	_frames(30)
	var last: Vector3 = _cam.global_position
	var done: Array[int] = [0]
	var _k: int = _rig.death_cam_done.connect(func(_w: Vector3) -> void: done[0] += 1)
	assert_int(_mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0)).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_frame()
	assert_bool(_rig.in_death_cam()).is_true()
	assert_float(_cam.global_position.distance_to(last)).is_less(60.0)   # continuous with the Chase pose
	var wreck: Vector3 = _rig.death.xform.origin
	for i: int in 30:
		_frame()
		var look: Vector3 = -_cam.global_transform.basis.z
		assert_bool(wreck.is_finite() and look.is_finite()).is_true()
	assert_int(done[0]).is_equal(0)
	while _rig.in_death_cam():
		_frame()
	assert_int(done[0]).is_equal(1)
	assert_int(_rig.player.kind).is_equal(TransitionPlayer.Kind.RELEASE)
	assert_int(_rig.tier).is_not_equal(CameraRig.Tier.CHASE)
	_play()
	_frame()
	assert_bool(_rig.driver.is_chase()).is_false()
	assert_vector(_cam.global_position).is_equal_approx(_orbit.controller.pose().origin, Vector3.ONE * 0.05)


func test_death_cam_holds_the_hold_time() -> void:
	var id: int = _dart()
	_possess(id)
	_play()
	_frames(10)
	var _w: CommandResult = _mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0))
	_mc.tick_once()
	var n: int = 0
	while _rig.in_death_cam() and n < 400:
		_frame()
		n += 1
	assert_int(absi(n - _frames_for(_rig.death.hold_s()))).is_less_equal(SLACK_FRAMES + 2)


func test_reduced_motion_shortens_the_move_fades_and_stops_the_death_orbit() -> void:
	_rig.reduced_motion = true
	var id: int = _dart()
	_frames(30)
	_possess(id)
	var peak: float = 0.0
	var n: int = 0
	while _rig.is_moving() and n < 120:
		_frame()
		peak = maxf(peak, _rig.fade)
		n += 1
	assert_int(absi(n - _frames_for(0.2))).is_less_equal(SLACK_FRAMES)
	assert_float(peak).is_greater(0.3)
	_frame()
	assert_float(_rig.fade).is_equal(0.0)
	assert_bool(_rig.death.reduced_motion).is_true()
	assert_bool(_rig.driver.chase.reduced_motion).is_true()


func test_a_siege_crawler_is_framed_from_its_size_outside_the_hull() -> void:
	var id: int = _spawn(&"siege_crawler", 0, 0, 0.0)
	assert_int(id).is_not_equal(0)
	var gd: GroundUnitDef = _c.ground_units[_mc.view().def_id(id) - DefRanges.GROUND_BASE]
	_frames(10)
	_possess(id)
	_play()
	_frames(60)
	assert_int(_rig.driver.chase.mode).is_equal(ChaseController.Mode.GROUND)
	assert_float(_rig.driver.chase.chase_distance()).is_greater_equal(gd.bounding_radius * 2.0)
	var pose: Transform3D = _mc.render_pose(_mc.alpha())
	assert_float(_cam.global_position.distance_to(pose.origin)).is_greater(gd.bounding_radius * 2.0)


func test_a_world_swap_drops_every_move_and_follows_the_loaded_possession() -> void:
	var id: int = _dart()
	_possess(id)
	_frames(10)
	var bytes: PackedByteArray = _mc.save_bytes()
	var res: Result = _mc.load_bytes(bytes, _c)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	_frames(5)
	assert_int(_rig.tier).is_equal(CameraRig.Tier.CHASE)
	assert_bool(_cam.global_position.is_finite()).is_true()
	assert_bool(_rig.in_death_cam()).is_false()
