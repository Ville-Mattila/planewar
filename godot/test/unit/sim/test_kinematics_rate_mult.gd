extends GdUnitTestSuite
## R0 A-178 (GD-37): `ShipState.rate_mult`, the caller-set input that scales the commanded pitch / yaw / roll rate targets of
## `Kinematics.step_ship` (the towing cap `flight_common.tow_turn_rate_mult`). Direct `step_ship` tests: this is the form the client
## prediction runs. A separate file because test_kinematics.gd is at the 400-line cap.

var _hauler: ShipDef
var _common: FlightCommonDef
var _rules: RulesDef
var _flat: Terrain
var _dt: float


func before_test() -> void:
	_hauler = FlightTestKit.ship(&"hauler")
	_common = FlightTestKit.common()
	_rules = FlightTestKit.rules()
	_flat = Terrain.new()
	_dt = FlightTestKit.dt(_rules)


func _step(s: ShipState, inp: PilotInput, def: ShipDef = _hauler) -> void:
	var _r: ShipState = Kinematics.step_ship(s, inp, def, _common, _rules, _flat, _dt)


func _full_stick() -> PilotInput:
	return FlightTestKit.input(0.0, 1.0, 1.0, 1.0, 0)


func test_the_default_is_one() -> void:
	assert_float(ShipState.new().rate_mult).is_equal(1.0)


func test_a_tow_cap_settles_all_three_axes_at_the_multiplier_times_the_def_rate() -> void:
	var s: ShipState = FlightTestKit.level(_hauler, 300.0, 0.0, 0.0)
	s.rate_mult = _common.tow_turn_rate_mult
	for _i: int in 30:
		_step(s, _full_stick())
	var m: float = _common.tow_turn_rate_mult
	var want: Vector3 = Vector3(deg_to_rad(_hauler.pitch_rate_dps), deg_to_rad(_hauler.yaw_rate_dps), deg_to_rad(_hauler.roll_rate_dps)) * m
	assert_vector(s.rates).is_equal_approx(want, Vector3.ONE * 0.0001)
	assert_float(m).is_less(1.0)


func test_the_default_is_bit_identical_to_the_uncapped_rate_law() -> void:
	var s: ShipState = FlightTestKit.level(_hauler, 300.0, 0.0, 0.0)       # rate_mult left at its default
	var ref: Vector3 = Vector3.ZERO
	var step: float = deg_to_rad(_hauler.rate_accel_dps2) * _dt
	var inputs: Array[PilotInput] = FlightTestKit.random_inputs(11, 60)
	for inp: PilotInput in inputs:
		if (inp.buttons & PilotInput.FLIP) != 0 or s.flip_time > 0.0:
			break                                                           # the stick law only; the flip has its own tests
		ref.x = move_toward(ref.x, clampf(inp.pitch, -1.0, 1.0) * deg_to_rad(_hauler.pitch_rate_dps), step)
		ref.y = move_toward(ref.y, clampf(inp.yaw, -1.0, 1.0) * deg_to_rad(_hauler.yaw_rate_dps), step)
		ref.z = move_toward(ref.z, clampf(inp.roll, -1.0, 1.0) * deg_to_rad(_hauler.roll_rate_dps), step)
		_step(s, inp)
		assert_vector(s.rates).is_equal(ref)                                # exact, not approximate
	var a: ShipState = FlightTestKit.level(_hauler, 300.0, _hauler.v_cruise, 0.0)
	var b: ShipState = FlightTestKit.level(_hauler, 300.0, _hauler.v_cruise, 0.0)
	b.rate_mult = 1.0
	for inp: PilotInput in FlightTestKit.random_inputs(5, 200):
		_step(a, inp)
		_step(b, inp)
	assert_array(FlightTestKit.state_bytes(a)).is_equal(FlightTestKit.state_bytes(b))


func test_step_ship_never_writes_rate_mult() -> void:
	for m: float in [0.0, 0.6, 1.0, 2.0]:
		var s: ShipState = FlightTestKit.level(_hauler, 300.0, _hauler.v_cruise, 0.0)
		s.rate_mult = m
		for inp: PilotInput in FlightTestKit.random_inputs(3, 120):
			_step(s, inp)
		assert_float(s.rate_mult).is_equal(m)


func test_the_rate_acceleration_and_the_flip_are_unaffected() -> void:
	var s: ShipState = FlightTestKit.level(_hauler, 300.0, 0.0, 0.0)
	s.rate_mult = _common.tow_turn_rate_mult
	_step(s, _full_stick())
	var accel: float = deg_to_rad(_hauler.rate_accel_dps2) * _dt                # the first tick moves by the full accel step
	assert_vector(s.rates).is_equal_approx(Vector3.ONE * accel, Vector3.ONE * 0.0001)
	var free: ShipState = FlightTestKit.level(_hauler, 300.0, _hauler.v_cruise, 0.0)
	var capped: ShipState = FlightTestKit.level(_hauler, 300.0, _hauler.v_cruise, 0.0)
	capped.rate_mult = _common.tow_turn_rate_mult
	var flip: PilotInput = FlightTestKit.input(0.0, 0.0, 0.0, 0.0, PilotInput.FLIP)
	_step(free, flip)
	_step(capped, flip)
	for _i: int in roundi(_hauler.flip_duration_s / _dt) - 1:
		_step(free, FlightTestKit.input(0.0, 0.0, 0.0, 0.0, 0))
		_step(capped, FlightTestKit.input(0.0, 0.0, 0.0, 0.0, 0))
	assert_vector(capped.fwd).is_equal(free.fwd)                                # the scripted flip ignores the cap
	assert_vector(capped.up).is_equal(free.up)
	assert_float(capped.flip_time).is_equal(free.flip_time)
