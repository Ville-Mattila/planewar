class_name Sux2Chase extends RefCounted
## UX-02 (S-UX-2) spike Chase rig: 06 s5.2 on CamMath, tuned by camera.json `chase`. Reference for UX-11's
## ChaseController, not shipped. Spike additions (camera.json chase._doc): the camera up is slewed toward the
## head-up target with CamMath.roll_toward at <= up_rate_max_dps (no one-frame flip at the top of a loop or a
## vertical pass), the bank-follow target fades by (1 - w), and the S-FLIGHT-1 hover view is speed-gated.
## `ground_radius` is Callable(dir: Vector3) -> float (distance of the ground from the moon centre).

var xform: Transform3D = Transform3D.IDENTITY   ## camera pose after update()
var fov: float = 70.0
var hover_w: float = 0.0                         ## 0 flight view .. 1 hover view
var up_step: float = 0.0                         ## this frame's signed roll_toward turn (radians)
var ground_radius: Callable = Callable()
var s_user: float = 1.0                          ## user distance scale (distance_user_min..max)
var up_rate_max: float = 0.0                     ## rad/s; tests may override to show the uncapped 06 formula
var roll_fade_by_vertical: bool = true           ## camera.json chase.roll_fade_by_vertical; tests may turn it off

var _c: Dictionary = {}
var _v_cruise: float = 110.0
var _v_dive: float = 190.0
var _primed: bool = false
var _d: Vector3 = Vector3.FORWARD
var _u: Vector3 = Vector3.UP
var _prefer: float = 1.0
var _phi_cam: float = 0.0
var _o: Vector3 = Vector3.ZERO
var _o_vel: Vector3 = Vector3.ZERO


func setup(t: Sux2Tuning, v_cruise: float, v_dive: float) -> void:
	_c = t.section("chase")
	_v_cruise = v_cruise
	_v_dive = v_dive
	fov = _n("fov_deg")
	up_rate_max = deg_to_rad(_n("up_rate_max_dps"))
	roll_fade_by_vertical = Sux2Tuning.as_flag(_c, "roll_fade_by_vertical")
	_primed = false


func reset() -> void:
	_primed = false


func _n(key: String) -> float:
	return Sux2Tuning.as_num(_c, key)


func _ground_r(dir: Vector3) -> float:
	if ground_radius.is_valid():
		var r: float = ground_radius.call(dir)
		return r
	return Sphere.PLANET_RADIUS


## One render frame: ship position p, body forward/up (unit), velocity v.
func update(p: Vector3, fwd: Vector3, up: Vector3, v: Vector3, boosting: bool, dt: float) -> void:
	var n: Vector3 = p.normalized()
	var d_star: Vector3 = _look_target(n, fwd, up, v)
	if not _primed:
		_d = d_star
		_u = CamMath.up_reference(_d, n, up)
		_phi_cam = 0.0
	else:
		_d = Sphere.slerp_dir(_d, d_star, 1.0 - exp(-dt / _n("tau_dir_s"))).normalized()
	var w: float = CamMath.vertical_weight(_d, n)
	var u_ref: Vector3 = CamMath.up_reference(_d, n, up)
	var phi: float = CamMath.bank_angle(Basis(fwd.cross(up), up, -fwd), n) * (1.0 - hover_w)
	var phi_t: float = CamMath.roll_target(phi, _n("k_roll"))
	if roll_fade_by_vertical:
		phi_t *= 1.0 - w
	_phi_cam += (phi_t - _phi_cam) * (1.0 - exp(-dt / _n("tau_roll_s")))
	var target_u: Vector3 = u_ref.rotated(_d, _phi_cam)
	var new_u: Vector3 = target_u if not _primed else CamMath.roll_toward(_u, target_u, _d, up_rate_max * dt, _prefer)
	var b: Basis = CamMath.view_basis(_d, new_u)
	up_step = atan2(_d.dot(_u.cross(b.y)), _u.dot(b.y)) if _primed else 0.0
	if absf(up_step) > 1e-5:
		_prefer = signf(up_step)
	_u = b.y
	_place(p, v, b, dt)
	_update_fov(v, boosting, dt)


func _place(p: Vector3, v: Vector3, b: Basis, dt: float) -> void:
	var stretch: float = clampf((v.length() - _v_cruise) / maxf(_v_dive - _v_cruise, 1.0), 0.0, 1.0)
	var dist: float = _n("distance_m") * s_user * (1.0 + _n("stretch") * stretch)
	var o_star: Vector3 = -_d * dist + b.y * dist * _n("height_ratio")
	if not _primed:
		_o = o_star
		_o_vel = Vector3.ZERO
		_primed = true
	var r: PackedVector3Array = CamMath.crit_damp(_o, _o_vel, o_star, _n("spring_omega"), dt)
	_o = r[0]
	_o_vel = r[1]
	var o: Vector3 = _o * _clear_fraction(p, _o)
	var cam: Vector3 = p + o
	var floor_r: float = _ground_r(cam) + _n("clearance_m")
	if cam.length() < floor_r:
		cam = cam.normalized() * floor_r
	xform = Transform3D(b, cam)


## 06 s5.2 clearance: sample the ship-camera segment at clearance_samples points; shorten to the farthest
## clear sample walking in from the camera end (never below clearance_min_frac).
func _clear_fraction(p: Vector3, o: Vector3) -> float:
	var k: int = maxi(int(_n("clearance_samples")), 1)
	var clr: float = _n("clearance_m")
	for i: int in range(k, 0, -1):
		var f: float = float(i) / float(k)
		var q: Vector3 = p + o * f
		if q.length() - _ground_r(q) >= clr:
			return maxf(f, _n("clearance_min_frac"))
	return _n("clearance_min_frac")


func _update_fov(v: Vector3, boosting: bool, dt: float) -> void:
	var stretch: float = clampf((v.length() - _v_cruise) / maxf(_v_dive - _v_cruise, 1.0), 0.0, 1.0)
	var t: float = _n("fov_deg") + (_n("fov_boost_deg") if boosting else 0.0) + _n("fov_dive_deg") * stretch
	fov += (t - fov) * (1.0 - exp(-dt / _n("fov_tau_s")))


## d* (06 s5.2) blended toward the speed-gated hover view (TA-30 REPORT s6; UX-02 gate).
func _look_target(n: Vector3, fwd: Vector3, up: Vector3, v: Vector3) -> Vector3:
	var d_flight: Vector3 = CamMath.look_target(fwd, v, _n("look_vel_min_mps"), _n("look_vel_blend"))
	var pitch: float = asin(clampf(fwd.dot(n), -1.0, 1.0))
	var slow: float = 1.0 - smoothstep(_n("hover_speed_lo_mps"), _n("hover_speed_hi_mps"), v.length())
	hover_w = smoothstep(deg_to_rad(_n("hover_pitch_lo_deg")), deg_to_rad(_n("hover_pitch_hi_deg")), pitch) * slow
	if hover_w <= 0.0:
		return d_flight
	var belly: Vector3 = CamMath.perp(-up, n)
	if belly.length_squared() < 1e-6:
		belly = CamMath.perp(fwd, n)
	if belly.length_squared() < 1e-6:
		return d_flight
	var dep: float = deg_to_rad(_n("hover_depression_deg"))
	var d_hover: Vector3 = (belly.normalized() * cos(dep) - n * sin(dep)).normalized()
	return Sphere.slerp_dir(d_flight, d_hover, hover_w).normalized()
