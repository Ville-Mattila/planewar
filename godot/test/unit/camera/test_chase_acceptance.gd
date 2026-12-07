extends GdUnitTestSuite
## UX-11 acceptance (06 UX-11, R0 C1-07) on ChaseController with the real Dart (Kinematics.step_ship, content
## defs, 30 Hz sim interpolated to 60 render fps by Sux2Flight, the stand-in for Prediction.render_state):
## camera never below 2.5 m AGL in a terrain-hugging replay over the cradle map (s_world1_r6000 is flat); no flip through a scripted
## loop; the reduced-motion variant (level horizon, fixed FOV, still no flip); and at 60 fps a Dart at 110 m/s
## gives a per-frame camera displacement whose standard deviation is < 10 % of its mean (control: raw ticks).

const FPS: float = 60.0
const DT: float = 1.0 / FPS
const HUG_AGL_M: float = 4.0

var _flight: Sux2Flight
var _c: ChaseController
var _terrain: Terrain
var _fov_span: Vector2 = Vector2(INF, -INF)


func _setup(map: String = "") -> void:
	_terrain = Terrain.new()
	if not map.is_empty():
		assert_int(_terrain.load_map("res://content/maps/" + map)).is_equal(OK)
	_flight = Sux2Flight.new()
	_flight.setup(_terrain)
	_c = ChaseController.new(CameraTuning.load_file())
	_c.set_ship(_flight.def.v_cruise, _flight.def.v_dive_max, _flight.def.presentation.raw)
	_c.ground_radius = _flight.ground_radius


func _spawn(lat_deg: float, lon_deg: float, agl: float, speed: float) -> void:
	var dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(lat_deg), deg_to_rad(lon_deg), 1.0)
	_flight.spawn(dir, agl, Sphere.tangent_frame(dir).y, speed)
	_flight.input.thrust = 1.0
	_c.reset()


func _frame(m: Sux2Metrics) -> void:
	_flight.advance(DT)
	_c.follow(_flight.p, _flight.fwd, _flight.up, _flight.v, _flight.boosting())
	_c.update(DT)
	m.add(_c.xform, _flight.ground_radius(_c.xform.origin), DT)
	m.add_horizon(_c.xform)
	_fov_span = Vector2(minf(_fov_span.x, _c.fov), maxf(_fov_span.y, _c.fov))


## Terrain-following pilot: hold HUG_AGL_M above the highest ground 0-1.8 s ahead, wings level.
func _hug_inputs() -> void:
	var p: Vector3 = _flight.state.p
	var n: Vector3 = p.normalized()
	var v: Vector3 = _flight.state.v
	var floor_r: float = _flight.ground_radius(n)
	for k: int in 6:
		floor_r = maxf(floor_r, _flight.ground_radius((p + v * (0.3 * float(k + 1))).normalized()))
	var vs_want: float = clampf((floor_r + HUG_AGL_M - p.length()) * 1.5, -25.0, 45.0)
	var speed: float = maxf(v.length(), 1.0)
	var pitch_want: float = asin(clampf(vs_want / speed, -0.8, 0.8))
	var pitch_now: float = asin(clampf(_flight.state.fwd.dot(n), -1.0, 1.0))
	_flight.input.pitch = clampf((pitch_want - pitch_now) * 4.0, -1.0, 1.0)
	var fwd: Vector3 = _flight.state.fwd
	var bank: float = CamMath.bank_angle(Basis(fwd.cross(_flight.state.up), _flight.state.up, -fwd), n)
	_flight.input.roll = clampf(-bank * 2.0, -1.0, 1.0)


## 45 s nap-of-the-earth replay over the cradle map (boost from 15 s, a pop-up every 8 s). Returns the metrics;
## `stats` gets ship_min_agl, arm_min, clipped (frames with the arm shortened below 33 m), relief span.
func _hug_replay(stats: Dictionary) -> Sux2Metrics:
	_spawn(15.0, 30.0, 40.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var ship_min_agl: float = INF
	var arm_min: float = INF
	var clipped: int = 0
	var relief: Vector2 = Vector2(INF, -INF)
	for i: int in roundi(45.0 * FPS):
		_hug_inputs()
		if i % 480 >= 300 and i % 480 < 330:
			_flight.input.pitch = 1.0    # pop-up from the deck: the trailing camera swings toward the ground
		if i == roundi(15.0 * FPS):
			_flight.input.buttons |= PilotInput.BOOST
		_frame(m)
		var gr: float = _flight.ground_radius(_flight.p.normalized())
		ship_min_agl = minf(ship_min_agl, _flight.p.length() - gr)
		arm_min = minf(arm_min, _c.xform.origin.distance_to(_flight.p))
		if _c.xform.origin.distance_to(_flight.p) < 33.0:
			clipped += 1
		relief = Vector2(minf(relief.x, gr - Sphere.PLANET_RADIUS), maxf(relief.y, gr - Sphere.PLANET_RADIUS))
	stats["ship_min_agl"] = ship_min_agl
	stats["arm_min"] = arm_min
	stats["clipped"] = clipped
	stats["relief"] = relief.y - relief.x
	return m


func test_terrain_hugging_replay_never_below_clearance() -> void:
	_setup("cradle")
	var st: Dictionary = {}
	var m: Sux2Metrics = _hug_replay(st)
	print(m.summary("ux11_terrain_hug") + " %s" % str(st))
	assert_float(st["relief"] as float).override_failure_message("replay must cross real relief").is_greater(300.0)
	assert_float(st["ship_min_agl"] as float).is_less(6.5)
	assert_int(st["clipped"] as int).override_failure_message("the clearance must engage").is_greater(0)
	assert_float(m.min_agl).is_greater_equal(2.5 - 1e-3)
	assert_int(m.nan_frames).is_equal(0)
	assert_int(m.flips).is_equal(0)


func test_control_without_clearance_the_replay_goes_below_ground() -> void:
	# Same replay with the clearance switched off by tuning: the camera dips under 2.5 m AGL, so the replay
	# above exercises the clearance rather than passing by construction.
	_setup("cradle")
	var t: CameraTuning = CameraTuning.load_file()
	var chase: Dictionary = t.section("chase")
	chase["clearance_m"] = -1000.0
	chase["clearance_min_frac"] = 1.0
	_c.configure(t)
	_c.set_ship(_flight.def.v_cruise, _flight.def.v_dive_max)
	var st: Dictionary = {}
	var m: Sux2Metrics = _hug_replay(st)
	print(m.summary("ux11_terrain_hug_no_clearance"))
	assert_float(m.min_agl).is_less(2.5)


## Pull a full loop; returns [inverted frames, head-up frames while inverted].
func _loop(m: Sux2Metrics) -> Vector2i:
	var h0: Vector3 = _flight.fwd
	var inv: Vector2i = Vector2i.ZERO
	var phase: int = 0
	_flight.input.pitch = 1.0
	for k: int in 720:
		_frame(m)
		var n: Vector3 = _flight.p.normalized()
		if _flight.up.dot(n) < -0.9:
			inv.x += 1
			if _c.xform.basis.y.dot(n) > 0.0:
				inv.y += 1
		if phase == 0 and _flight.fwd.dot(h0) < -0.9:
			phase = 1
		elif phase == 1 and _flight.fwd.dot(h0) > 0.97:
			break
	_flight.input.pitch = 0.0
	for k: int in 90:
		_frame(m)
	return inv


func test_scripted_loop_never_flips() -> void:
	_setup()
	_spawn(20.0, 30.0, 600.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var inv: Vector2i = _loop(m)
	print(m.summary("ux11_loop") + " inverted=%d head_up_inverted=%d" % [inv.x, inv.y])
	assert_bool(m.ok()).override_failure_message(m.summary("ux11_loop")).is_true()
	assert_int(inv.x).is_greater(5)
	assert_float(m.max_roll_dps).is_less_equal(300.0 + 1.0)
	assert_float(_c.xform.basis.y.dot(_flight.p.normalized())).is_greater(0.9)


func test_reduced_motion_variant_loop_turn_and_boost() -> void:
	_setup()
	_c.reduced_motion = true
	_spawn(20.0, 30.0, 600.0, 110.0)
	var m: Sux2Metrics = Sux2Metrics.new()
	var _inv: Vector2i = _loop(m)
	print(m.summary("ux11_reduced_loop"))
	assert_bool(m.ok()).override_failure_message(m.summary("ux11_reduced_loop")).is_true()
	# Level 60 deg banked turn with boost: the horizon stays level and the FOV never moves.
	_spawn(20.0, 30.0, 600.0, 110.0)
	_flight.input.buttons |= PilotInput.BOOST
	_fov_span = Vector2(INF, -INF)
	var turn: Sux2Metrics = _level_turn(4.0)
	print(turn.summary("ux11_reduced_turn") + " fov=%.2f..%.2f" % [_fov_span.x, _fov_span.y])
	assert_bool(turn.ok()).is_true()
	assert_float(turn.max_horizon_roll_deg).is_less(1.0)
	assert_float(_fov_span.y - _fov_span.x).is_equal(0.0)


func test_reduced_motion_off_rolls_in_the_same_turn() -> void:
	# Control for the variant above: the same turn tilts the horizon by about k_roll x bank (0.35 x 60 deg).
	_setup()
	_spawn(20.0, 30.0, 600.0, 110.0)
	_flight.input.buttons |= PilotInput.BOOST
	var turn: Sux2Metrics = _level_turn(4.0)
	print(turn.summary("ux11_turn"))
	assert_float(turn.max_horizon_roll_deg).is_between(15.0, 25.0)


## Hold a 60 deg bank with the pitch stick on vertical speed (a level turn).
func _level_turn(seconds: float) -> Sux2Metrics:
	var turn: Sux2Metrics = Sux2Metrics.new()
	for i: int in roundi(seconds * FPS):
		var n: Vector3 = _flight.p.normalized()
		var fwd: Vector3 = _flight.fwd
		var bank: float = CamMath.bank_angle(Basis(fwd.cross(_flight.up), _flight.up, -fwd), n)
		_flight.input.roll = clampf((deg_to_rad(60.0) - bank) / deg_to_rad(40.0), -1.0, 1.0)
		_flight.input.pitch = clampf(-_flight.v.dot(n) / 10.0, -1.0, 1.0)
		_frame(turn)
	return turn


## Per-frame camera displacement over `seconds` of level flight at 110 m/s: Vector2(mean, std) in metres.
## raw_ticks feeds the 30 Hz tick state instead of the render-interpolated pose (the C1-07 judder).
func _displacement(seconds: float, raw_ticks: bool) -> Vector2:
	_setup()
	_spawn(10.0, 40.0, 800.0, 110.0)
	_flight.input.thrust = 0.0
	var steps: PackedFloat32Array = PackedFloat32Array()
	var prev: Vector3 = Vector3.ZERO
	for i: int in roundi((1.0 + seconds) * FPS):
		_flight.advance(DT)
		var s: ShipState = _flight.state
		if raw_ticks:
			_c.follow(s.p, s.fwd, s.up, s.v)
		else:
			_c.follow(_flight.p, _flight.fwd, _flight.up, _flight.v)
		_c.update(DT)
		if i >= roundi(FPS):
			var _a: bool = steps.push_back(_c.xform.origin.distance_to(prev))
		prev = _c.xform.origin
	var mean: float = 0.0
	for x: float in steps:
		mean += x
	mean /= float(steps.size())
	var var_sum: float = 0.0
	for x: float in steps:
		var_sum += (x - mean) * (x - mean)
	return Vector2(mean, sqrt(var_sum / float(steps.size())))


func test_60fps_displacement_variance_below_10_percent() -> void:
	var smooth: Vector2 = _displacement(4.0, false)
	var raw: Vector2 = _displacement(4.0, true)
	var cv: float = smooth.y / smooth.x
	var cv_raw: float = raw.y / raw.x
	print("UX11 displacement_60fps mean_m=%.3f std_m=%.4f cv=%.4f var_over_mean2=%.5f | raw_ticks cv=%.3f" % [
		smooth.x, smooth.y, cv, cv * cv, cv_raw])
	assert_float(smooth.x).is_equal_approx(110.0 / FPS, 0.2)
	assert_float(cv).is_less(0.1)
	assert_float(cv_raw).is_greater(0.5)
