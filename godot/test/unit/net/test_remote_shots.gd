extends GdUnitTestSuite
## NET-67: PROJECTILE_BATCH shots behind NetSimView: launch from the shooter's replicated pose, straight flight, end at
## range, HIT or fuse; the HIT-before-batch memory; ProjectilePools draws them once (own shots too); hostile input.

const HZ: float = 30.0

var _w: SimWorld
var _rig: NetViewRig
var _cs: ClientSession
var _ship: int = 0
var _core: int = 0


func after() -> void:
	SlopedMapKit.remove_all()


func before_test() -> void:
	_w = WorldTestKit.world()
	_core = WorldTestKit.spawn(_w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	_ship = WorldTestKit.spawn(_w, &"dart", 0, 0, WorldTestKit.at(400.0, 0.0), Vector3(0.0, 60.0, 0.0))
	for _i: int in 3:
		_w.step()
	_rig = NetViewRig.new(_w, WorldTestKit.content())
	_cs = _rig.add_client(0, 0)
	for _t: int in 40:                                                    # the world steps through the join: clocks agree
		_tick()
	assert_int(_cs.state).is_equal(ClientSession.State.PLAYING)


func _tick() -> void:
	_w.step()
	_rig.send_tick(_w.tick())
	_rig.pump()


func _ref() -> int:
	return EntityId.slot(_ship)


static func _weapon(id: StringName) -> int:
	var c: ContentSet = WorldTestKit.content()
	for k: int in c.weapons.size():
		if c.weapons[k].id == id:
			return k
	return -1


func _batch(tick: int, weapon: StringName, seed_value: int, fuse: int = -1) -> PackedByteArray:
	var s: ShotBuffer = ShotBuffer.new()
	s.clear(tick)
	s.add_q(_ship, _weapon(weapon), seed_value, 0, 0, fuse)
	return ProjectileBatch.encode(tick, s, PackedInt32Array([_ref()]), 0, 1)


## Snapshots run until the render tick passes `tick`.
func _render_past(tick: int) -> void:
	_tick()                                                               # the view samples at least once
	for _i: int in 90:
		if _cs.render_tick() > float(tick):
			return
		_tick()


func _read() -> Array:
	var p: PackedVector3Array = PackedVector3Array()
	var v: PackedVector3Array = PackedVector3Array()
	var info: PackedInt32Array = PackedInt32Array()
	var n: int = _cs.view().read_shots(p, v, info)
	return [n, p, v, info]


func test_a_shot_is_launched_from_the_shooters_muzzle_and_flies_straight() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 7))
	assert_int(_read()[0]).is_equal(0)                                   # the render tick has not reached the spawn
	_render_past(at)
	var got: Array = _read()
	assert_int(got[0]).is_equal(1)
	var p: PackedVector3Array = got[1]
	var v: PackedVector3Array = got[2]
	var info: PackedInt32Array = got[3]
	var slug: int = info[NetSimView.SHOT_PROJECTILE]
	assert_array(Array(info)).is_equal([_ref(), 7, at, 0, slug])
	assert_str(String(WorldTestKit.content().projectiles[slug - DefRanges.PROJECTILE_BASE].id)).is_equal("slug_light")
	var view: NetSimView = _cs.view()
	var speed: float = view.defs.shot_speed[_weapon(&"gun_dart")]
	assert_float(speed).is_equal(700.0)
	var fwd: Vector3 = -view.basis(_ship).z
	assert_float((v[0] - view.vel(_ship) - fwd * speed).length()).is_less(2.0)
	var age: float = (view.render_tick - float(at)) / HZ
	var expected: Vector3 = view.pos(_ship) + (v[0] - view.vel(_ship)) * age + fwd * view.radius(_ship)
	assert_float(p[0].distance_to(expected)).is_less(2.0)
	_tick()
	var later: PackedVector3Array = _read()[1]
	assert_float(later[0].distance_to(p[0])).is_equal_approx(v[0].length() / HZ, 1.0)
	assert_bool(view.projectiles_near(p[0], 1.0e5, 0xFF).is_empty()).is_true()      # no EntityId (R0 A-112)
	view.sample(float(at) - 0.5)                                        # a clock correction steps back: stays out
	assert_int(_read()[0]).is_equal(1)


func test_a_shot_ends_at_its_projectiles_lifetime() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 1))
	var life: int = _cs.view().defs.shot_life[_weapon(&"gun_dart")]
	assert_int(life).is_equal(35)                                         # slug_light 1.15 s at 30 Hz
	_render_past(at + life - 3)
	assert_int(_read()[0]).is_equal(1)
	_render_past(at + life)
	assert_int(_read()[0]).is_equal(0)
	assert_int(_cs.view().shots.tracker.count()).is_equal(0)


func test_a_hit_ends_the_shot_it_names_when_the_render_tick_reaches_it() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 3))
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 4))
	var t: ShotTracker = _cs.view().shots.tracker
	assert_bool(t.remove_hit(_ref(), 3, at + 4)).is_true()
	assert_bool(t.remove_hit(_ref(), 9, at + 4)).is_false()
	_render_past(at + 1)
	assert_int(_read()[0]).is_equal(2)                                    # the HIT is still ahead of the render time
	_render_past(at + 4)
	var got: Array = _read()
	assert_int(got[0]).is_equal(1)
	assert_int((got[3] as PackedInt32Array)[1]).is_equal(4)


func test_a_hit_that_overtakes_its_batch_still_ends_the_shot_and_only_that_one() -> void:
	var at: int = _w.tick()
	var t: ShotTracker = _cs.view().shots.tracker
	assert_bool(t.remove_hit(_ref(), 3, at + 3)).is_false()              # channel 3 before channel 2
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 3))
	_render_past(at + 3)
	assert_int(_read()[0]).is_equal(0)
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at + 6, &"gun_dart", 3))    # a later shot with the seed byte reused
	_render_past(at + 7)
	assert_int(_read()[0]).is_equal(1)


func test_a_flak_shell_bursts_once_at_its_fuse() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 1, 8))
	var bursts: PackedVector3Array = PackedVector3Array()
	_render_past(at + 1)
	assert_int(_cs.view().read_bursts(bursts)).is_equal(0)
	_render_past(at + 8)
	assert_int(_cs.view().read_bursts(bursts)).is_equal(1)
	var t: ShotTracker = _cs.view().shots.tracker
	assert_int(t.count()).is_equal(0)
	assert_int(_cs.view().read_bursts(bursts)).is_equal(0)


func test_a_hit_before_the_fuse_bursts_the_shell_there() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 2, 30))
	var _h: bool = _cs.view().shots.tracker.remove_hit(_ref(), 2, at + 5)
	_render_past(at + 5)
	var bursts: PackedVector3Array = PackedVector3Array()
	assert_int(_cs.view().read_bursts(bursts)).is_equal(1)
	assert_int(_read()[0]).is_equal(0)


func test_projectile_pools_draw_each_batch_shot_once_and_burst_once() -> void:
	var pools: ProjectilePools = auto_free(ProjectilePools.new())
	add_child(pools)
	pools.setup(32)
	var fx: VfxPool = auto_free(VfxPool.new())
	add_child(fx)
	fx.setup(32)
	pools.weapon_driver = WeaponVfxDriver.new(WeaponVfx.new(fx))
	pools.weapon_driver.setup(WorldTestKit.content().projectiles)
	pools.weapon_driver.local_owner = 0                                   # the shooter is the local pilot's own ship
	var at: int = _w.tick()
	for _copy: int in 2:                                                  # the server's two sends
		_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 5))
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 6, 6))
	_render_past(at + 1)
	var view: NetSimView = _cs.view()
	var ids: PackedInt32Array = view.projectiles_near(view.pos(_ship), 3000.0, 0xFF)    # the app's own call: no batch shot
	assert_bool(pools.weapon_driver.local_fire(view.pos(_ship), -view.basis(_ship).z)).is_true()   # the FIRE1 press
	var flashes: int = fx.active_count()
	pools.sync(view, ids)
	assert_int(pools.remote_shots).is_equal(2)
	assert_int(pools.instance_total()).is_equal(2)
	assert_int(fx.active_count()).is_equal(flashes)                       # the press's flash only: none for the own shots
	_render_past(at + 6)
	pools.sync(_cs.view(), PackedInt32Array())
	pools.sync(_cs.view(), PackedInt32Array())
	assert_int(pools.instance_total()).is_equal(1)
	assert_int(pools.bursts).is_equal(1)


func test_an_unknown_weapon_slot_or_shooter_is_never_drawn_and_never_throws() -> void:
	var at: int = _w.tick()
	var s: ShotBuffer = ShotBuffer.new()
	s.clear(at)
	s.add_q(_ship, 127, 1, 0, 0, 3)
	s.add_q(_ship, 0, 2, 127, -127)
	_cs.receive(Protocol.CH_SNAPSHOT, ProjectileBatch.encode(at, s, PackedInt32Array([_ref(), 0xFFFE]), 0, 2))
	_render_past(at + 3)
	assert_int(_read()[0]).is_equal(0)
	_render_past(at + _cs.view().defs.shot_max_life)
	assert_int(_cs.view().shots.tracker.count()).is_equal(0)


func test_random_batches_never_throw() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 67
	var good: PackedByteArray = _batch(_w.tick(), &"gun_dart", 1, 4)
	for i: int in 2000:
		var b: PackedByteArray = good.duplicate()
		for _k: int in 1 + rng.randi_range(0, 3):
			b[rng.randi_range(1, b.size() - 1)] = rng.randi_range(0, 255)
		_cs.receive(Protocol.CH_SNAPSHOT, b)
		if i % 200 == 0:
			_tick()
			var _r: Array = _read()
	assert_int(_cs.view().shots.tracker.count()).is_less_equal(ShotTracker.MAX_LIVE)


func test_a_reconnect_reset_forgets_the_shots() -> void:
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(_w.tick(), &"gun_dart", 1))
	_cs.view().reset_state()
	assert_int(_cs.view().shots.tracker.count()).is_equal(0)


## The Dart's nose pinned per tick: before the shot it turns at `deg_s` about its right axis (a pull-up) and keeps
## turning after it. The batch arrives 6 ticks late, as behind a lossy link. Returns [spawn tick, position, velocity] of
## the sim's shot fired straight ahead at that tick.
func _late_shot(deg_s: float, dropped_snapshot: bool) -> Array:
	var st: EntityStore = _w.store()
	var s: int = EntityId.slot(_ship)
	var rate: float = deg_to_rad(deg_s) / HZ
	var turn: Callable = func() -> void:
		var right: Vector3 = st.fwd[s].cross(st.up[s]).normalized()
		st.fwd[s] = st.fwd[s].rotated(right, rate)
		st.up[s] = st.up[s].rotated(right, rate)
	for _i: int in 12:
		turn.call()
		_tick()
	var at: int = _w.tick() + 1
	turn.call()
	_w.step()
	if not dropped_snapshot:
		_rig.send_tick(at)
	var view: SimView = _w.view()
	var fwd: Vector3 = -view.basis(_ship).z
	var from: Vector3 = view.pos(_ship) + fwd * view.radius(_ship)
	var vel: Vector3 = view.vel(_ship) + fwd * 700.0
	_rig.pump()
	for _i: int in 6:
		turn.call()
		_tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 9))
	_tick()
	return [at, from, vel]


## Distance from the drawn shot to the sim's straight shot at the render tick, and the direction error in degrees.
func _error(truth: Array) -> Vector2:
	var got: Array = _read()
	assert_int(got[0]).is_equal(1)
	var at: int = truth[0]
	var from: Vector3 = truth[1]
	var vel: Vector3 = truth[2]
	var p: Vector3 = from + vel * ((_cs.view().render_tick - float(at)) / HZ)
	return Vector2((got[1] as PackedVector3Array)[0].distance_to(p), rad_to_deg((got[2] as PackedVector3Array)[0].angle_to(vel)))


func test_a_turning_shooters_shot_leaves_with_the_heading_of_its_spawn_tick() -> void:
	var e: Vector2 = _error(_late_shot(120.0, false))
	assert_float(e.y).is_less(1.0)                                        # the sampled pose is 24 degrees on by now
	assert_float(e.x).is_less(4.0)


func test_without_the_spawn_frame_the_shot_is_taken_back_to_where_it_left() -> void:
	var truth: Array = _late_shot(0.0, true)
	assert_object(_cs.decoder.store.frame_at(int(truth[0]))).is_null()
	var e: Vector2 = _error(truth)
	assert_float(e.x).is_less(5.0)                                        # without `- own * age_s`: > 10 m ahead


func test_a_shot_keeps_its_team_after_its_shooter_left_the_roster() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 4))
	_render_past(at)
	_rig.send_remove(0, _ref())
	_rig.pump()
	assert_bool(_cs.roster_sync.roster.has(_ref())).is_false()
	var got: Array = _read()
	assert_int(got[0]).is_equal(1)
	assert_int((got[3] as PackedInt32Array)[NetSimView.SHOT_TEAM]).is_equal(0)


func test_shots_beyond_the_draw_range_of_the_camera_are_not_drawn() -> void:
	var pools: ProjectilePools = auto_free(ProjectilePools.new())
	add_child(pools)
	pools.setup(32)
	var cam: Camera3D = auto_free(Camera3D.new())
	add_child(cam)
	cam.make_current()
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 4))
	_render_past(at)
	var p: Vector3 = (_read()[1] as PackedVector3Array)[0]
	cam.global_position = p + p.normalized() * (ProjectilePools.REMOTE_RANGE_M - 10.0)
	pools.sync(_cs.view(), PackedInt32Array())
	assert_int(pools.instance_total()).is_equal(1)
	cam.global_position = p + p.normalized() * (ProjectilePools.REMOTE_RANGE_M + 10.0)
	pools.sync(_cs.view(), PackedInt32Array())
	assert_int(pools.instance_total()).is_equal(0)


func test_a_hit_that_names_no_projectile_ends_no_shot() -> void:
	var at: int = _w.tick()
	_cs.receive(Protocol.CH_SNAPSHOT, _batch(at, &"gun_dart", 0))
	var ram: Array[SimEvent] = [EventRig.ev(SimEvent.Kind.HIT, _core, _ship, 8.0, 0)]     # part 0, seed field 0
	_rig.send_events(ram)
	_rig.pump()
	_render_past(at + 4)
	assert_int(_read()[0]).is_equal(1)
	var slug: Array[SimEvent] = [EventRig.ev(SimEvent.Kind.HIT, _core, _ship, 8.0, 0, PackedByteArray([1, 0]))]
	_rig.send_events(slug)
	_rig.pump()
	_render_past(_w.tick())
	assert_int(_read()[0]).is_equal(0)


## Shots fired level and east (uphill) from over the pad at +X, on a ramp rising 15 degrees to the east (the client's
## terrain only). Stepped one render tick at a time; returns per shot the render tick it was gone at (born = 0).
func _over_the_ramp(weapon: StringName, alts: PackedFloat32Array, fuse: int = -1) -> PackedInt32Array:
	var view: NetSimView = _cs.view()
	var terrain: Terrain = Terrain.new()
	SlopedMapKit.load_into(terrain, 15.0)
	view.terrain = terrain
	var born: int = _w.tick()
	var slot: int = _weapon(weapon)
	var t: ShotTracker = view.shots.tracker
	for k: int in alts.size():
		var _n: int = t.accept(_batch(born, weapon, k + 1, fuse), born)
		t.end_at(k, born + view.defs.shot_life[slot])
		t.launch(k, WorldTestKit.at(alts[k]), Vector3(0.0, view.defs.shot_speed[slot], 0.0), 0)
	var gone: PackedInt32Array = PackedInt32Array()
	var _r: int = gone.resize(alts.size())
	for age: int in range(1, view.defs.shot_life[slot] + 1):
		view.render_tick = float(born + age)
		view.shots.step(view)
		for k: int in alts.size():
			if gone[k] == 0 and not t.seed_byte.has(k + 1):
				gone[k] = age
	return gone


func test_a_shot_into_a_hill_ends_at_the_tick_it_reaches_the_ground() -> void:
	# 50 m up, level: the ramp (0.27 m per metre) meets it about 203 m out, 700 m/s = 23.3 m per tick
	var gone: PackedInt32Array = _over_the_ramp(&"gun_dart", PackedFloat32Array([50.0]))
	assert_int(gone[0]).is_equal(9)


func test_a_shot_that_clears_the_ridge_flies_on_beside_one_that_does_not() -> void:
	# 250 m up the ramp stays under the shot for its whole 805 m; 50 m up it does not
	var gone: PackedInt32Array = _over_the_ramp(&"gun_dart", PackedFloat32Array([50.0, 250.0]))
	assert_int(gone[0]).is_equal(9)
	assert_int(gone[1]).is_equal(_cs.view().defs.shot_life[_weapon(&"gun_dart")])


func test_a_flak_shell_that_flies_into_a_hill_bursts_there() -> void:
	var gone: PackedInt32Array = _over_the_ramp(&"flak_gun", PackedFloat32Array([50.0]), 100)
	assert_int(gone[0]).is_equal(20)     # 300 m/s: at 200 m the shell is 0.15 m up, inside its 0.5 m radius
	var bursts: PackedVector3Array = PackedVector3Array()
	assert_int(_cs.view().read_bursts(bursts)).is_equal(1)
	assert_float(bursts[0].y).is_equal_approx(200.0, 1.0)
