extends GdUnitTestSuite
## UX-65: MatchView runs the 03 s10.2 frame loop on a running offline match: 120 headless frames on tiny_test with a
## scripted Dart firing give bound views, projectile instances, spawned effects and handled sounds; a load rebuilds the pools.

const SCENE: String = "res://scenes/app/match.tscn"

var _mc: MatchController
var _mv: MatchView
var _mount: Node3D
var _cam: Camera3D
var _c: ContentSet


func before_test() -> void:
	_c = Ai16Kit.content()
	_mc = auto_free(MatchController.new()) as MatchController
	add_child(_mc)
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"tiny_test"
	s.seed_value = 7
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(1, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	_cam = auto_free(Camera3D.new()) as Camera3D
	add_child(_cam)
	_cam.global_position = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 600.0)
	_mount = auto_free((load(SCENE) as PackedScene).instantiate()) as Node3D
	add_child(_mount)
	_mv = auto_free(MatchView.new()) as MatchView
	_mount.add_child(_mv)
	assert_int(_mv.bind(_mc, _c, _cam)).is_equal(OK)


func _spawn_dart() -> int:
	var dir: Vector3 = _mc.view().pos(_mc.view().structures()[0]).normalized()
	var sd: ShipDef = _c.ships[(_c.entity_index[&"dart"] as int) - DefRanges.SHIP_BASE]
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var p: Vector3 = dir * (Sphere.PLANET_RADIUS + 400.0)
	var cmd: Command = CommandPayload.debug_spawn(0, (_c.entity_index[&"dart"] as int), 0, 0, p, fwd * sd.v_cruise, fwd)
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == 0 and DefRanges.kind_of(_mc.view().def_id(e.a)) == DefRanges.K_SHIP:
			return e.a
	return 0


func _frame() -> void:
	_mc.advance(1.0 / float(_c.rules.tick_hz))
	_mv._process(1.0 / 60.0)


func test_frame_loop_binds_views_projectiles_effects_and_sounds() -> void:
	var id: int = _spawn_dart()
	assert_int(id).is_not_equal(0)
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	_cam.global_position = _mc.view().pos(id) + _mc.view().pos(id).normalized() * 40.0
	_mc.router.sampler = func() -> PilotInput:
		var p: PilotInput = PilotInput.new()
		p.buttons = PilotInput.FIRE1
		return p
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	var max_proj: int = 0
	for _i: int in 120:
		_frame()
		max_proj = maxi(max_proj, _mv.projectiles.instance_total())
	assert_int(_mv.entity_pool.bound_count()).is_greater(0)
	assert_int(max_proj).is_greater(0)
	assert_int(_mv.vfx_pool.spawned_total).is_greater(0)
	assert_int(_mv.sfx_router.handled).is_greater(0)
	assert_int(_mv.renderer.visible_chunks()).is_greater(0)


func test_local_override_follows_the_possessed_pose() -> void:
	var id: int = _spawn_dart()
	var _r: CommandResult = _mc.possess(id)
	_mc.tick_once()
	_mc.tick_once()
	_mv._process(1.0 / 60.0)
	assert_object(_mv.entity_pool.view_for(id)).is_not_null()


func test_a_load_rebuilds_the_pools() -> void:
	for _i: int in 5:
		_frame()
	var bytes: PackedByteArray = _mc.save_bytes()
	var before: VfxPool = _mv.vfx_pool
	assert_bool(_mc.load_bytes(bytes, _c).ok).is_true()
	_frame()
	assert_int(_mv.rebuilds).is_equal(1)
	assert_object(_mv.vfx_pool).is_not_same(before)
	for _i: int in 5:
		_frame()
	assert_int(_mv.rebuilds).is_equal(1)


func test_bind_refuses_a_missing_camera() -> void:
	var mv: MatchView = auto_free(MatchView.new()) as MatchView
	assert_int(mv.bind(_mc, _c, null)).is_equal(ERR_UNCONFIGURED)


func test_camera_hook_runs_before_the_planet_plan() -> void:
	var seen: Array[float] = []
	_mv.camera_hook = func(d: float) -> void: seen.append(d)
	_mv._process(0.25)
	assert_int(seen.size()).is_equal(1)
	assert_float(seen[0]).is_equal(0.25)


func test_the_mount_scene_has_no_script_and_hosts_the_view() -> void:
	assert_object(_mount.get_script()).is_null()
	assert_object(_mv.get_parent()).is_same(_mount)
	var base: Vector3 = _mc.view().pos(_mc.view().structures()[0])
	_cam.global_position = base + base.normalized() * 60.0
	for _i: int in 3:
		_frame()
	assert_int(_mv.entity_pool.bound_count()).is_greater(0)


func test_frame_order_follows_03_s10_2() -> void:
	_mv.trace_on = true
	_mv.camera_hook = func(_d: float) -> void: pass
	_frame()
	var want: PackedStringArray = PackedStringArray(["start", "override", "camera_hook", "planet", "entity_sync", "projectile_sync", "pool_updates", "audio"])
	assert_array(Array(_mv.trace)).is_equal(Array(want))


func _limiters() -> int:
	var n: int = 0
	for i: int in AudioServer.get_bus_effect_count(0):
		if AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter:
			n += 1
	return n


func test_the_native_limiter_is_applied_once_across_two_binds() -> void:
	var first: int = _limiters()
	var mv2: MatchView = auto_free(MatchView.new()) as MatchView
	add_child(mv2)
	assert_int(mv2.bind(_mc, _c, _cam)).is_equal(OK)
	assert_int(_limiters()).is_equal(first)
	if not OS.has_feature("web"):
		assert_int(first).is_equal(1)
