extends GdUnitTestSuite
## UX-02 (S-UX-2) Chase acceptance, headless: the real Dart (Kinematics.step_ship, content defs) flies loops,
## inverted flight, a split-S, a barrel roll and a pole crossing at 60 render fps (30 Hz sim, interpolated);
## the spike rig (godot/test/golden/camera) must never flip, NaN or dip below the 2.5 m clearance. A control
## run with the up-slew cap removed (the plain 06 s5.2 formula) must flip at the top of the loop.

const FPS: float = 60.0
const DT: float = 1.0 / FPS

var _flight: Sux2Flight
var _rig: Sux2Rig


func before_test() -> void:
	_flight = Sux2Flight.new()
	_flight.setup(Terrain.new())
	_rig = Sux2Rig.new()
	_rig.setup(Sux2Tuning.load_file(), _flight.def.v_cruise, _flight.def.v_dive_max, _flight.ground_radius)


func _spawn(lat_deg: float, agl: float, speed: float) -> void:
	var dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(lat_deg), deg_to_rad(30.0), 1.0)
	_flight.spawn(dir, agl, Sphere.tangent_frame(dir).y, speed)
	_flight.input.thrust = 1.0
	_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, false)
	_rig.start_chase()


## Fly `seconds` with `inputs` = [pitch, yaw, roll] (held); feeds metrics; returns frames where the ship was
## inverted (up . n < -0.9) and the camera stayed head-up (y_cam . n > 0) as x, inverted frames as y.
func _fly(seconds: float, inputs: Vector3, m: Sux2Metrics) -> Vector2i:
	_flight.input.pitch = inputs.x
	_flight.input.yaw = inputs.y
	_flight.input.roll = inputs.z
	var inv: Vector2i = Vector2i.ZERO
	for i: int in maxi(roundi(seconds * FPS), 1):
		_flight.advance(DT)
		_rig.set_ship(_flight.p, _flight.fwd, _flight.up, _flight.v, _flight.boosting())
		_rig.update(DT)
		m.add(_rig.xform, _flight.ground_radius(_rig.xform.origin), DT)
		var n: Vector3 = _flight.p.normalized()
		if _flight.up.dot(n) < -0.9:
			inv.y += 1
			if _rig.xform.basis.y.dot(n) > 0.0:
				inv.x += 1
	return inv


## Fly `seconds` holding `pitch` while a P-controller rolls the ship to `bank_deg` (+ = right wing down).
func _fly_bank(seconds: float, bank_deg: float, pitch: float, m: Sux2Metrics) -> Vector2i:
	var inv: Vector2i = Vector2i.ZERO
	for i: int in roundi(seconds * FPS):
		var n: Vector3 = _flight.p.normalized()
		var bank: float = CamMath.bank_angle(Basis(_flight.fwd.cross(_flight.up), _flight.up, -_flight.fwd), n)
		var err: float = wrapf(deg_to_rad(bank_deg) - bank, -PI, PI)
		inv += _fly(DT, Vector3(pitch, 0.0, clampf(err / deg_to_rad(40.0), -1.0, 1.0)), m)
	return inv


func test_loop_never_flips_and_stays_head_up_over_the_top() -> void:
	_spawn(20.0, 600.0, 110.0)
	var h0: Vector3 = _flight.fwd
	var m: Sux2Metrics = Sux2Metrics.new()
	var max_hover: float = 0.0
	var inv: Vector2i = Vector2i.ZERO
	var phase: int = 0
	for k: int in 600:
		inv += _fly(DT, Vector3(1.0, 0.0, 0.0), m)
		max_hover = maxf(max_hover, _rig.chase.hover_w)
		if phase == 0 and _flight.fwd.dot(h0) < -0.9:
			phase = 1
		elif phase == 1 and _flight.fwd.dot(h0) > 0.97:
			break
	inv += _fly(1.5, Vector3.ZERO, m)
	print(m.summary("loop"))
	print("SUX2 loop inverted_frames=%d head_up_while_inverted=%d" % [inv.y, inv.x])
	assert_bool(m.ok()).override_failure_message(m.summary("loop")).is_true()
	assert_int(inv.y).is_greater(5)
	assert_int(inv.x).is_greater(0)       # the capped roll-over completes while the ship is still inverted
	assert_float(_rig.xform.basis.y.dot(_flight.p.normalized())).is_greater(0.9)
	assert_float(max_hover).is_less(0.01)
	assert_float(m.max_roll_dps).is_less_equal(300.0 + 1.0)


func test_control_uncapped_06_formula_flips_in_the_loop() -> void:
	_spawn(20.0, 600.0, 110.0)
	_rig.chase.up_rate_max = 1e6
	var m: Sux2Metrics = Sux2Metrics.new()
	var _inv: Vector2i = _fly(4.0, Vector3(1.0, 0.0, 0.0), m)
	print(m.summary("loop_uncapped_control"))
	assert_int(m.flips).is_greater(0)


func test_inverted_flight_keeps_the_camera_head_up() -> void:
	_spawn(10.0, 800.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly_bank(1.5, 180.0, 0.0, m)
	var inv: Vector2i = _fly_bank(4.0, 180.0, 0.0, m)
	print(m.summary("inverted"))
	assert_bool(m.ok()).override_failure_message(m.summary("inverted")).is_true()
	var n: Vector3 = _flight.p.normalized()
	assert_float(_flight.up.dot(n)).is_less(-0.9)
	assert_float(_rig.xform.basis.y.dot(n)).is_greater(0.9)
	assert_int(inv.x).is_equal(inv.y)
	assert_int(inv.y).is_greater(200)


func test_split_s_and_vertical_dive_do_not_flip() -> void:
	_spawn(-15.0, 1400.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly_bank(1.5, 180.0, 0.0, m)
	var _b: Vector2i = _fly_bank(0.6, 180.0, 0.0, m)
	var _c: Vector2i = _fly(1.4, Vector3(1.0, 0.0, 0.0), m)   # pull through: nose straight down
	var _d: Vector2i = _fly(0.8, Vector3.ZERO, m)
	var _e: Vector2i = _fly(1.2, Vector3(1.0, 0.0, 0.0), m)   # pull out
	print(m.summary("split_s"))
	assert_bool(m.ok()).override_failure_message(m.summary("split_s")).is_true()
	assert_float(m.min_agl).is_greater_equal(2.5 - 1e-3)


func test_barrel_roll_and_vertical_climb_do_not_flip() -> void:
	_spawn(40.0, 700.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly(3.0, Vector3(0.4, 0.0, 1.0), m)
	var _b: Vector2i = _fly(0.8, Vector3(1.0, 0.0, 0.0), m)   # to vertical
	var _c: Vector2i = _fly(1.5, Vector3(0.0, 0.0, 0.6), m)   # roll on the vertical
	var _d: Vector2i = _fly(1.5, Vector3(-1.0, 0.0, 0.0), m)  # push back over
	print(m.summary("barrel_vertical"))
	assert_bool(m.ok()).override_failure_message(m.summary("barrel_vertical")).is_true()


func test_pole_crossing_in_chase_is_smooth() -> void:
	_spawn(88.6, 300.0, 110.0)
	_flight.input.thrust = 0.6
	var lon0: float = Sphere.lat_lon(_flight.p).y
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly(6.0, Vector3.ZERO, m)
	var lat: float = rad_to_deg(Sphere.lat_lon(_flight.p).x)
	assert_float(absf(rad_to_deg(wrapf(Sphere.lat_lon(_flight.p).y - lon0, -PI, PI)))).is_greater(170.0)
	print(m.summary("chase_pole") + " end_lat=%.2f" % lat)
	assert_bool(m.ok()).override_failure_message(m.summary("chase_pole")).is_true()
	assert_float(lat).is_less(89.0)
	assert_float(m.max_rot_deg).is_less(2.0)


func test_hover_view_engages_only_when_slow() -> void:
	_spawn(0.0, 40.0, 4.0)
	var n: Vector3 = _flight.state.p.normalized()
	_flight.state.up = -Sphere.tangent_frame(n).y
	_flight.state.fwd = n
	_flight.state.v = n * 2.0
	_flight.input.thrust = 0.3
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly(0.5, Vector3.ZERO, m)
	assert_float(_rig.chase.hover_w).is_greater(0.9)
	assert_bool(m.ok()).is_true()


func test_clearance_keeps_the_camera_above_ground() -> void:
	_spawn(5.0, 4.0, 110.0)
	var n: Vector3 = _flight.state.p.normalized()
	var f: Vector3 = _flight.state.fwd
	_flight.state.fwd = (f * cos(deg_to_rad(35.0)) + n * sin(deg_to_rad(35.0))).normalized()
	_flight.state.up = CamMath.perp(n, _flight.state.fwd).normalized()
	_rig.start_chase()
	var m: Sux2Metrics = Sux2Metrics.new()
	var _a: Vector2i = _fly(1.0, Vector3.ZERO, m)
	print(m.summary("clearance"))
	assert_float(m.min_agl).is_greater_equal(2.5 - 1e-3)
	assert_bool(m.ok()).is_true()


## Climb at ~80 deg nose-up (the near-vertical view, w = 1) while rolling on the climb; returns the largest angle
## (deg) between the camera up and the ship up seen in the view plane once the climb is established.
func _vertical_roll_offset(fade: bool) -> float:
	_spawn(30.0, 500.0, 140.0)
	_rig.chase.roll_fade_by_vertical = fade
	var m: Sux2Metrics = Sux2Metrics.new()
	var worst: float = 0.0
	for i: int in roundi(4.0 * FPS):
		var n: Vector3 = _flight.p.normalized()
		var climb: float = asin(clampf(_flight.fwd.dot(n), -1.0, 1.0))
		var pitch: float = clampf((deg_to_rad(80.0) - climb) / deg_to_rad(15.0), -1.0, 1.0)
		var roll: float = 0.7 if i > roundi(1.5 * FPS) else 0.0
		var _v: Vector2i = _fly(DT, Vector3(pitch, 0.0, roll), m)
		var d: Vector3 = -_rig.xform.basis.z
		if i > roundi(1.8 * FPS) and CamMath.vertical_weight(d, n) > 0.99:
			var ship_up: Vector3 = CamMath.perp(_flight.up, d).normalized()
			worst = maxf(worst, rad_to_deg(ship_up.angle_to(_rig.xform.basis.y)))
	assert_bool(m.ok()).override_failure_message(m.summary("vertical_roll")).is_true()
	return worst


func test_roll_fade_by_vertical_keeps_a_near_vertical_view_on_the_ship_up() -> void:
	# camera.json chase.roll_fade_by_vertical: near vertical (w = 1) the view already follows the ship up, and the
	# bank-follow roll (bank_angle is ill-defined there) must not be added on top. Control: without the fade the
	# camera rolls off the ship up by up to the 30 deg roll clamp while the ship rolls on the climb.
	var with_fade: float = _vertical_roll_offset(true)
	before_test()
	var without: float = _vertical_roll_offset(false)
	print("SUX2 vertical_roll offset_deg with_fade=%.1f without_fade=%.1f" % [with_fade, without])
	assert_float(with_fade).is_less(3.0)
	assert_float(without).is_greater(10.0)
