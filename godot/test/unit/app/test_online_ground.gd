extends GdUnitTestSuite
## APP-02 + NET-68: a tower and a ground unit possessed online through the controller (TARGET link): pose from the
## interpolated view, aim and fire work, no LINK_WEAK; ship -> tower -> ship switches the prediction off and on.

var _rig: AppOnlineRig
var _mc: OnlineMatchController
var _stick: PilotInput = PilotInput.new()
var _alerts: Array[int] = []
var _turret: int = 0
var _crawler: int = 0
var _foe: int = 0


## Units are spawned before the join: a spawn steps the server alone.
func before_test() -> void:
	_rig = AppOnlineRig.new()
	_rig.server.set_fault_model(NetPresets.model("TARGET"))
	var w: SimWorld = _rig.world
	CombatTestKit.power(w, 0, 0)
	w.economy().supply.refill = false                      # else refills hide the shots
	_turret = CombatTestKit.spawn(w, &"autocannon_turret", 0, 0, _ground(0.012, 2.0))
	_crawler = CombatTestKit.spawn(w, &"siege_crawler", 0, 0, _ground(-0.014, 2.0))
	_foe = CombatTestKit.spawn(w, &"dart", 1, 1, _ground(0.3, 1500.0))
	_mc = auto_free(_rig.join()) as OnlineMatchController
	_stick = PilotInput.new()
	_alerts = []
	_mc.router.sampler = func() -> PilotInput:
		var p: PilotInput = PilotInput.new()
		p.thrust = _stick.thrust
		p.pitch = _stick.pitch
		p.yaw = _stick.yaw
		p.buttons = _stick.buttons
		return p
	var _a: int = _mc.ticked.connect(func(_t: int) -> void:
		for e: SimEvent in _mc.events():
			if e.kind == SimEvent.Kind.ALERT:
				_alerts.append(e.a))
	assert_bool(_rig.play()).is_true()
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	_rig.step(60)


## `alt` above the terrain, `ang` radians of arc from the own Core.
func _ground(ang: float, alt: float) -> Vector3:
	var v: SimView = _rig.world.view()
	var core: Vector3 = v.pos(v.structures()[0]).normalized()
	var dir: Vector3 = core.rotated(core.cross(Vector3.UP).normalized(), ang)
	return dir * (Sphere.PLANET_RADIUS + _rig.world.terrain().height_at(dir) + alt)


func _take(id: int) -> void:
	var _p: CommandResult = _mc.possess(id)
	_rig.step(30)
	assert_int(_mc.possessed_id).is_equal(id)


## The unit is sent but not predicted and drawn where the view has it.
func _assert_view_posed(id: int) -> void:
	assert_bool(_mc.client.prediction.flying()).is_true()
	assert_bool(_mc.client.prediction.predicted).is_false()
	assert_vector(_mc.render_pose(1.0).origin).is_equal_approx(_mc.view().pos(id), Vector3.ONE * 0.5)


func test_a_tower_aims_and_fires_online() -> void:
	_take(_turret)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.TURRET)
	_assert_view_posed(_turret)
	var s: int = EntityId.slot(_turret)
	var fwd0: Vector3 = _rig.world.store().fwd[s]
	_stick.yaw = 1.0
	_rig.step(30)
	assert_float(fwd0.angle_to(_rig.world.store().fwd[s])).is_greater(0.5)
	assert_float(fwd0.angle_to(-_mc.render_pose(1.0).basis.z)).is_greater(0.3)
	_stick.yaw = 0.0
	_stick.pitch = 1.0
	_rig.step(8)
	_stick.pitch = 0.0
	_rig.step(12)
	var spot: Vector3 = _rig.world.store().pos[s] + _rig.world.store().fwd[s] * 300.0
	var ammo0: int = _rig.world.view().ammo(_turret)
	_stick.buttons = PilotInput.FIRE1
	for _k: int in 40:
		CombatTestKit.move(_rig.world, _foe, spot)
		_rig.step()
	assert_int(_rig.world.view().ammo(_turret)).is_less(ammo0)
	assert_array(_alerts).not_contains([AlertKind.Kind.LINK_WEAK])


func test_a_ground_unit_drives_online() -> void:
	_take(_crawler)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.GROUND)
	_assert_view_posed(_crawler)
	var from: Vector3 = _rig.world.view().pos(_crawler)
	var barrel0: float = _rig.world.view().barrel_elevation(_crawler)
	_stick.thrust = 1.0
	_stick.pitch = 1.0
	_rig.step(60)
	_assert_view_posed(_crawler)
	assert_float(_rig.world.view().pos(_crawler).distance_to(from)).is_greater(5.0)
	assert_float(_rig.world.view().barrel_elevation(_crawler)).is_greater(barrel0 + 0.05)
	assert_array(_alerts).not_contains([AlertKind.Kind.LINK_WEAK])


func test_ship_tower_ship() -> void:
	var dart: int = _rig.spawn_dart()
	_stick.thrust = 0.8
	_take(dart)
	assert_bool(_mc.client.prediction.predicted).is_true()
	_stick.thrust = 0.0
	_take(_turret)
	_assert_view_posed(_turret)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.TURRET)
	_stick.thrust = 0.8
	_take(dart)
	assert_bool(_mc.client.prediction.predicted).is_true()
	assert_vector(_mc.render_pose(1.0).origin).is_equal_approx(_mc.client.prediction.render_state(1.0).p, Vector3.ONE * 0.01)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
