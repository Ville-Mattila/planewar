extends GdUnitTestSuite
## FEAT-36 (08 I-16): a scripted closed-loop flight through AssistStack with the touch default profile. A small
## kinematic ship on the moon sphere flies the PilotInput the stack writes; Cruise must recapture and hold heading,
## speed and altitude (AGL below 300 m AGL, else the radius) within tolerance, and count as a FULL-tier assist.

const DT: float = 1.0 / 30.0
const TOUCH: int = InputClass.Kind.TOUCH
const PTR: int = InputClass.Kind.POINTER
const PITCH_RATE: float = 1.2
const YAW_RATE: float = 0.8
const ROLL_RATE: float = 2.5
const THRUST_ACCEL: float = 40.0
const DRAG: float = 0.05
const HEADING_TOL_RAD: float = 0.05    # about 3 deg
const ALT_TOL_M: float = 5.0
const SPEED_TOL_MPS: float = 5.0
const HANDLE: float = 0.9   # touch throttle handle (sticky): auto-throttle target = 0.9 x 110 = 99 m/s

var _pos: Vector3
var _basis: Basis
var _speed: float
var _st: AssistState
var _profile: AssistProfile


func before_test() -> void:
	_pos = Vector3(0.0, Sphere.PLANET_RADIUS + 120.0, 0.0)
	_basis = Basis.IDENTITY
	_speed = 100.0
	_st = AssistState.new()
	_profile = AssistProfile.build(TOUCH, TOUCH, false, {})


func _ctx(agl_override: float = -1.0) -> AssistContext:
	var c: AssistContext = AssistContext.new()
	c.valid = true
	c.pos = _pos
	c.up = _pos.normalized()
	c.basis = _basis
	c.vel = _dir() * _speed
	c.agl = _pos.length() - Sphere.PLANET_RADIUS if agl_override < 0.0 else agl_override
	c.cruise_speed = 110.0
	return c


## Velocity direction: the nose pitched down by the nose trim (a ship flies level with its nose trim_deg up).
func _dir() -> Vector3:
	return _basis * (Basis(Vector3.RIGHT, -deg_to_rad(_profile.theta_trim_deg)) * Vector3.FORWARD)


## One tick: the stack runs on `raw`, then the ship integrates the resulting PilotInput.
func _step(raw: PilotInput) -> PilotInput:
	var out: PilotInput = AssistStack.apply(raw, _ctx(), _profile, _st, DT)
	_basis = _basis * Basis(Vector3.RIGHT, out.pitch * PITCH_RATE * DT) * Basis(Vector3.UP, out.yaw * YAW_RATE * DT) \
		* Basis(Vector3.BACK, -out.roll * ROLL_RATE * DT)
	_basis = _basis.orthonormalized()
	var brake: float = 1.0 if (out.buttons & PilotInput.BRAKE) != 0 else 0.0
	_speed = maxf(0.0, _speed + (out.thrust * THRUST_ACCEL - DRAG * _speed - brake * THRUST_ACCEL) * DT)
	var old_up: Vector3 = _pos.normalized()
	_pos += _dir() * _speed * DT
	var rot: Quaternion = Quaternion(old_up, _pos.normalized())   # carry the frame over the curvature
	_basis = Basis(rot) * _basis
	return out


func _fly(seconds: float, raw_fn: Callable = Callable()) -> void:
	for i: int in int(seconds / DT):
		var raw: PilotInput = raw_fn.call(i) if raw_fn.is_valid() else AssistKit.raw(0.0, 0.0, 0.0, HANDLE)
		_step(raw)


func _heading_err() -> float:
	var n: Vector3 = _pos.normalized()
	return absf(AssistMath.signed_angle(AssistMath.heading(_basis, n), _st.cruise_heading, n))


func test_cruise_is_on_for_touch_default() -> void:
	assert_bool(_profile.cruise).is_true()
	assert_int(_profile.tier).is_equal(AssistProfile.Tier.FULL)


func test_neutral_flight_captures_and_holds_heading_speed_altitude() -> void:
	_fly(1.0)   # settle: capture after the neutral delay
	assert_bool(_st.cruise_on).is_true()
	var target_alt: float = _st.cruise_alt
	var target_speed: float = HANDLE * 110.0
	# disturbance: yawed 25 deg, 15 deg bank, nose 6 deg down
	_basis = _basis * Basis(Vector3.UP, deg_to_rad(25.0)) * Basis(Vector3.BACK, deg_to_rad(15.0)) \
		* Basis(Vector3.RIGHT, deg_to_rad(-6.0))
	_fly(15.0)
	assert_float(_heading_err()).is_less(HEADING_TOL_RAD)
	assert_float(absf(_pos.length() - Sphere.PLANET_RADIUS - target_alt)).is_less(ALT_TOL_M)
	assert_float(absf(_speed - target_speed)).is_less(SPEED_TOL_MPS)


func test_holds_over_a_long_flight_across_the_curvature() -> void:
	_fly(1.0)
	var target_alt: float = _st.cruise_alt
	_fly(60.0)   # about 6 km along the sphere: heading and altitude must not drift
	assert_float(_heading_err()).is_less(HEADING_TOL_RAD)
	assert_float(absf(_pos.length() - Sphere.PLANET_RADIUS - target_alt)).is_less(ALT_TOL_M)


func test_stick_offsets_the_target_and_release_recaptures() -> void:
	_fly(1.0)
	var first: Vector3 = _st.cruise_heading
	_fly(1.0, func(_i: int) -> PilotInput: return AssistKit.raw(0.0, 0.0, 0.8, HANDLE))   # roll stick: cruise drops
	assert_bool(_st.cruise_on).is_false()
	_fly(1.0)
	assert_bool(_st.cruise_on).is_true()
	assert_float(_st.cruise_heading.angle_to(first)).is_greater(HEADING_TOL_RAD)   # a new target
	_fly(8.0)
	assert_float(_heading_err()).is_less(HEADING_TOL_RAD)


func test_datum_altitude_above_300_m_agl_holds_the_radius() -> void:
	_pos = Vector3(0.0, Sphere.PLANET_RADIUS + 500.0, 0.0)
	_fly(1.0)
	assert_bool(_st.cruise_use_agl).is_false()
	var radius: float = _st.cruise_alt
	_basis = _basis * Basis(Vector3.RIGHT, deg_to_rad(8.0))   # nose up 8 deg
	_fly(20.0)
	assert_float(absf(_pos.length() - radius)).is_less(ALT_TOL_M)


func test_cruise_counts_as_an_assist_in_the_ranked_tier_rule() -> void:
	assert_bool(AssistProfile.build(TOUCH, TOUCH, true, {}).cruise).is_true()
	assert_bool(AssistProfile.build(TOUCH, PTR, true, {}).cruise).is_false()    # min(touch, pointer) = Raw
	assert_bool(AssistProfile.build(PTR, TOUCH, true, {}).cruise).is_false()
	assert_bool(AssistProfile.build(InputClass.Kind.GAMEPAD, InputClass.Kind.GAMEPAD, true, {"cruise": true}).cruise).is_false()
	assert_bool(AssistProfile.build(PTR, PTR, true, {"cruise": true}).cruise).is_false()   # a pref cannot lift it


func test_without_auto_throttle_cruise_holds_the_captured_speed() -> void:
	_profile.auto_throttle = false
	_fly(1.0)
	var target_speed: float = _st.cruise_speed_hold
	_speed = target_speed - 20.0   # a disturbance: slowed by 20 m/s
	_fly(15.0)
	assert_float(absf(_speed - target_speed)).is_less(SPEED_TOL_MPS)
