class_name ChaseController extends RefCounted
## Chase tier camera (06 s5.2; UX-11), ported from the UX-02 spike rig. Pure and time-stepped like
## OrbitController: the caller feeds the followed pose every `_process` frame with follow() (the possessed ship's
## Prediction.render_state, or the LocalSimView two-tick interpolation until NET-18; never raw ticks, R0 C1-07),
## then calls update(dt) and reads `xform` / `fov`. No Nodes, no signals, no sim reads; tuning from camera.json
## (R0 A-43) through CameraTuning, with SPEC_DEFAULTS (06 s5.2 numbers) as the documented defaults.
## UX-02 additions: the camera up slews toward the head-up target through CamMath.roll_toward at <= up_rate_max
## (no one-frame flip at the top of a loop, K12), the bank-follow target is faded by (1 - w), and the
## S-FLIGHT-1 hover view is gated to speeds below hover_speed_hi_mps.

enum Mode { FLIGHT, TURRET, GROUND }

## 06 s5.2 values; camera.json `chase` overrides each key (A-43). Nested blocks mirror the file.
const SPEC_DEFAULTS: Dictionary = {
	"distance_m": 35.0, "distance_user_min": 0.8, "distance_user_max": 1.3, "height_ratio": 0.2,
	"stretch": 0.15, "spring_omega": 12.0, "look_vel_min_mps": 20.0, "look_vel_blend": 0.25, "tau_dir_s": 0.08,
	"k_roll": 0.35, "roll_clamp_deg": 30.0, "roll_fade_lo_deg": 90.0, "roll_fade_hi_deg": 150.0,
	"tau_roll_s": 0.25, "roll_fade_by_vertical": true, "vertical_lo_deg": 35.0, "vertical_hi_deg": 15.0,
	"up_rate_max_dps": 300.0, "clearance_m": 2.5, "clearance_samples": 4, "clearance_min_frac": 0.4, "frame_max_deg": 20.0, "frame_hold_s": 2.0,
	"fov_deg": 70.0, "fov_user_min_deg": 60.0, "fov_user_max_deg": 90.0, "fov_boost_deg": 6.0,
	"fov_dive_deg": 4.0, "fov_tau_s": 0.3, "free_look_yaw_deg": 150.0, "free_look_pitch_deg": 60.0,
	"free_look_return_tau_s": 0.2, "hover_pitch_lo_deg": 30.0, "hover_pitch_hi_deg": 60.0,
	"hover_depression_deg": 20.0, "hover_speed_lo_mps": 25.0, "hover_speed_hi_mps": 45.0,
	"turret": {"pivot_m": 8.0, "back_m": 12.0, "up_m": 3.0, "tau_dir_s": 0.05},
	"ground": {"distance_m": 18.0, "height_m": 6.0, "k_roll": 0.0},
	"structure": StructureClearance.SPEC_DEFAULTS,
}
const _EPS2: float = 1e-6

var mode: Mode = Mode.FLIGHT
var xform: Transform3D = Transform3D.IDENTITY    ## camera pose after update()
var fov: float = 0.0                              ## vertical FOV (deg) after update(); configure() seeds it
var hover_w: float = 0.0                          ## 0 flight view .. 1 hover view (FLIGHT only)
var _framing: float = 0.0                         # K25 weight: hover_w, held for frame_hold_s after it
var _off: Vector3 = Vector3.ZERO                  # K24: what the structures move the camera by
var ground_radius: Callable = Callable()          ## (dir: Vector3) -> float: ground distance from the moon centre
var s_user: float = 1.0                           ## option: chase distance scale, clamped to distance_user_min..max
var fov_user_deg: float = 0.0                     ## option: base FOV (configure(): fov_deg), clamped to min..max
var roll_follow: float = 1.0                      ## option "roll follow 0-100 %": scales k_roll
var free_roll: bool = false                       ## option FREE_ROLL: k_roll 1, unclamped, no inverted fade
var reduced_motion: bool = false                  ## k_roll 0 and a fixed FOV (06 s5.2, s10)
var up_rate_max: float = 0.0                      ## rad/s cap on the camera-up roll (camera.json up_rate_max_dps)
var roll_fade_by_vertical: bool = true            ## camera.json chase.roll_fade_by_vertical

var _c: Dictionary = {}
var _tur: Dictionary = {}
var _gnd: Dictionary = {}
var _presentation: Dictionary = {}
var _structures: StructureClearance = StructureClearance.new()
var _d0: float = 0.0
var _v_cruise: float = INF                       # INF until set_ship(): no dive stretch
var _v_dive: float = INF
var _primed: bool = false
var _p: Vector3 = Vector3.ZERO
var _fwd: Vector3 = Vector3.FORWARD
var _up: Vector3 = Vector3.UP
var _v: Vector3 = Vector3.ZERO
var _boost: bool = false
var _aim: Vector3 = Vector3.ZERO
var _fl: Vector2 = Vector2.ZERO
var _fl_target: Vector2 = Vector2.ZERO
var _d: Vector3 = Vector3.FORWARD
var _u: Vector3 = Vector3.UP
var _prefer: float = 1.0
var _phi_cam: float = 0.0
var _o: Vector3 = Vector3.ZERO
var _o_vel: Vector3 = Vector3.ZERO


func _init(tuning: CameraTuning = null) -> void:
	configure(tuning if tuning != null else CameraTuning.new())


## Reads camera.json `chase` (missing keys: SPEC_DEFAULTS); fov_user_deg and up_rate_max take the file's values.
func configure(tuning: CameraTuning) -> void:
	_c = _merge(tuning.section("chase"), SPEC_DEFAULTS)
	var spec_tur: Dictionary = SPEC_DEFAULTS["turret"]
	var spec_gnd: Dictionary = SPEC_DEFAULTS["ground"]
	_tur = _merge(tuning.section("chase/turret"), spec_tur)
	_gnd = _merge(tuning.section("chase/ground"), spec_gnd)
	_structures.configure(tuning)
	fov_user_deg = _n("fov_deg")
	fov = fov_user_deg
	up_rate_max = deg_to_rad(_n("up_rate_max_dps"))
	var spec_fade: bool = SPEC_DEFAULTS["roll_fade_by_vertical"]
	roll_fade_by_vertical = CameraTuning.as_flag(tuning.section("chase"), "roll_fade_by_vertical", spec_fade)
	_refresh_d0()
	reset()


## The followed unit: def speeds for the dive stretch and its raw presentation block (PresentationDef.raw) for D0
## (R0 A-177: presentation.camera.chase_distance_m, else camera.json chase.distance_m / ground.distance_m).
func set_ship(v_cruise: float, v_dive: float, presentation: Dictionary = {}) -> void:
	_v_cruise = v_cruise
	_v_dive = v_dive
	_presentation = presentation
	_refresh_d0()
	reset()


## D0 in use for the current mode and unit (before s_user and the dive stretch).
func chase_distance() -> float:
	return _d0


## FLIGHT (ships), TURRET (possessed towers: p = structure, fwd = aim), GROUND (ground units). Hard cut.
func set_mode(m: Mode) -> void:
	if m == mode:
		return
	mode = m
	_refresh_d0()
	reset()


## The followed pose this frame: render-interpolated position, body forward and up (unit), velocity.
func follow(p: Vector3, fwd: Vector3, up: Vector3, v: Vector3, boosting: bool = false) -> void:
	_p = p
	if fwd.length_squared() > _EPS2:
		_fwd = fwd.normalized()
	if up.length_squared() > _EPS2:
		_up = up.normalized()
	_v = v
	_boost = boosting


## The drawn structures to stay outside of (`StructureClearance.set_structures`); kept by reference until the next call.
func set_structures(base: PackedVector3Array, size: PackedVector2Array) -> void:
	_structures.set_structures(base, size)


## MOUSE_AIM: d* = the aim direction (06 s5.2). Vector3.ZERO returns to the flight look target.
func set_aim(dir: Vector3) -> void:
	_aim = dir.normalized() if dir.length_squared() > _EPS2 else Vector3.ZERO


## Free look from a held stick / drag, each axis -1..1 (+ = look right / up); (0, 0) on release returns the view
## with free_look_return_tau_s. Not in TURRET (the view is the aim).
func set_free_look(yaw01: float, pitch01: float) -> void:
	_fl_target = Vector2(clampf(yaw01, -1.0, 1.0) * deg_to_rad(_n("free_look_yaw_deg")),
			clampf(pitch01, -1.0, 1.0) * deg_to_rad(_n("free_look_pitch_deg")))


## Current free-look offset (yaw, pitch) in radians.
func free_look_offset() -> Vector2:
	return _fl


## The next update() snaps to the target pose (possess, mode change; transitions are UX-14's).
func reset() -> void:
	_primed = false


func update(dt: float) -> void:
	var n: Vector3 = _p.normalized() if _p.length_squared() > _EPS2 else Vector3.UP
	_fl = _fl_target if not _primed else _fl.lerp(_fl_target, 1.0 - exp(-dt / _n("free_look_return_tau_s")))
	var d_star: Vector3 = _look_target(n)
	if not _primed:
		_d = d_star
	else:
		var tau: float = _nt("tau_dir_s") if mode == Mode.TURRET else _n("tau_dir_s")
		_d = Sphere.slerp_dir(_d, d_star, 1.0 - exp(-dt / tau)).normalized()
	var b: Basis = _head_up(n, dt)
	_framing = maxf(hover_w, _framing - dt / _n("frame_hold_s")) if _primed else hover_w
	var stretch: float = 0.0
	if mode == Mode.FLIGHT and is_finite(_v_cruise) and is_finite(_v_dive):
		stretch = clampf((_v.length() - _v_cruise) / maxf(_v_dive - _v_cruise, 1.0), 0.0, 1.0)
	if mode == Mode.TURRET:
		# 06 s5.2 "3 m up" is along the camera up b.y (= n for a level aim), so the pivot stays framed aiming high.
		var pivot: Vector3 = _p + n * _nt("pivot_m")
		_set_pose(b, pivot, -_d * _nt("back_m") + b.y * _nt("up_m"), dt)
	else:
		_place(b, stretch, dt)
	_update_fov(stretch, dt)
	_primed = true


## Head-up basis (06 s5.2) with the UX-02 capped up slew. Roll gain 0 in reduced motion and TURRET.
func _head_up(n: Vector3, dt: float) -> Basis:
	var w: float = smoothstep(cos(deg_to_rad(_n("vertical_lo_deg"))), cos(deg_to_rad(_n("vertical_hi_deg"))),
			absf(_d.dot(n)))
	var u_ref: Vector3 = _up_reference(n, w)
	var phi_t: float = 0.0
	var k: float = _roll_gain()
	if k > 0.0:
		var phi: float = CamMath.bank_angle(Basis(_fwd.cross(_up), _up, -_fwd), n) * (1.0 - hover_w)
		if free_roll and not reduced_motion and mode == Mode.FLIGHT:
			phi_t = phi
		else:
			var lim: float = deg_to_rad(_n("roll_clamp_deg"))
			var fade: float = smoothstep(deg_to_rad(_n("roll_fade_lo_deg")), deg_to_rad(_n("roll_fade_hi_deg")), absf(phi))
			phi_t = clampf(k * phi, -lim, lim) * (1.0 - fade)
		if roll_fade_by_vertical:
			phi_t *= 1.0 - w
	if _primed:
		_phi_cam += (phi_t - _phi_cam) * (1.0 - exp(-dt / _n("tau_roll_s")))
	else:
		_phi_cam = phi_t
	var target_u: Vector3 = u_ref.rotated(_d, _phi_cam)
	if not _primed:
		var b0: Basis = CamMath.view_basis(_d, target_u)
		_u = b0.y
		return b0
	var b: Basis = CamMath.view_basis(_d, CamMath.roll_toward(_u, target_u, _d, up_rate_max * dt, _prefer))
	var step: float = atan2(_d.dot(_u.cross(b.y)), _u.dot(b.y))
	if absf(step) > 1e-5:
		_prefer = signf(step)
	_u = b.y
	return b


func _roll_gain() -> float:
	if reduced_motion or mode == Mode.TURRET:
		return 0.0
	var follow_k: float = clampf(roll_follow, 0.0, 1.0)
	if mode == Mode.GROUND:
		return _ng("k_roll") * follow_k
	if free_roll:
		return 1.0
	return _n("k_roll") * follow_k


## normalize(lerp(perp(n, d), perp(u, d), w)) with the tuned w; never degenerate.
func _up_reference(n: Vector3, w: float) -> Vector3:
	var r: Vector3 = CamMath.perp(n, _d).lerp(CamMath.perp(_up, _d), w)
	if r.length_squared() < _EPS2:
		r = CamMath.perp(_up, _d)
	if r.length_squared() < _EPS2:
		return CamMath.view_basis(_d, Vector3.UP).y
	return r.normalized()


## Spring arm (06 s5.2): o* = -d D + y_cam H, critically damped at spring_omega.
func _place(b: Basis, stretch: float, dt: float) -> void:
	var s: float = clampf(s_user, _n("distance_user_min"), _n("distance_user_max"))
	var dist: float = _d0 * s * (1.0 + _n("stretch") * stretch)
	var height: float = dist * _n("height_ratio")
	if mode == Mode.GROUND:
		height = dist * _ng("height_m") / maxf(_ng("distance_m"), 1.0)
	var o_star: Vector3 = -_d * dist + b.y * height
	if not _primed:
		_o = o_star
		_o_vel = Vector3.ZERO
	else:
		var r: PackedVector3Array = CamMath.crit_damp(_o, _o_vel, o_star, _n("spring_omega"), dt)
		_o = r[0]
		_o_vel = r[1]
	_set_pose(b, _p, _o, dt)


## Clearance (06 s5.2): shorten the arm to the farthest clear sample of the origin-camera segment (never below
## clearance_min_frac), then lift the camera along its radial to clearance_m above the ground, then out of any
## structure (K24).
func _set_pose(b: Basis, origin: Vector3, o: Vector3, dt: float) -> void:
	var cam: Vector3 = origin + o * _clear_fraction(origin, o)
	var floor_r: float = _ground_r(cam) + _n("clearance_m")
	if cam.length() < floor_r:
		cam = cam.normalized() * floor_r
	if _framing > 0.0:
		b = _keep_in_frame(b, origin - cam)
	_move_off_structures(cam, dt)
	if _off != Vector3.ZERO:
		var moved: Vector3 = cam + _off
		var low: float = _ground_r(moved) + _n("clearance_m")
		if moved.length() < low:
			moved = moved.normalized() * low
		if mode != Mode.TURRET:   # the turret view is the aim; else turn with the unit so it keeps its place on screen
			b = Basis(Quaternion((origin - cam).normalized(), (origin - moved).normalized())) * b
		cam = moved
	xform = Transform3D(b, cam)


## K24: `_off` follows the structure rule (over the roof in the hover view and for frame_hold_s after it, on the ground
## and in a turret; else the short dodge), never faster than flight_shift_mps, plus twice the unit's own speed under
## the roof rule. The limit also smooths the change of rule and a structure that appears or goes.
func _move_off_structures(cam: Vector3, dt: float) -> void:
	var roof: bool = mode != Mode.FLIGHT or _framing > 0.0
	var target: Vector3 = cam.normalized() * _structures.lift(cam) if roof else _structures.dodge(cam, _v)
	var rate: float = _structures.flight_shift_mps + (2.0 * _v.length() if roof else 0.0)
	_off = _off.move_toward(target, rate * dt) if _primed else target


## Take-off (K25): the spring lags while the look direction swings from the hover view to the climb, which left only
## the ship's tail on screen. In the hover view and for frame_hold_s after it, the ship stays within frame_max_deg.
func _keep_in_frame(b: Basis, to: Vector3) -> Basis:
	var fwd: Vector3 = -b.z
	var off: float = fwd.angle_to(to)
	var limit: float = deg_to_rad(_n("frame_max_deg"))
	if off <= limit:
		return b
	var w: float = smoothstep(0.0, 0.5, _framing)   # full for half the hold, then fades out
	return CamMath.view_basis(fwd.slerp(to.normalized(), w * (off - limit) / off), b.y)   # keeps the capped roll


func _clear_fraction(origin: Vector3, o: Vector3) -> float:
	var k: int = maxi(roundi(_n("clearance_samples")), 1)
	var clr: float = _n("clearance_m")
	var min_frac: float = _n("clearance_min_frac")
	for i: int in range(k, 0, -1):
		var f: float = float(i) / float(k)
		var q: Vector3 = origin + o * f
		if q.length() - _ground_r(q) >= clr:
			return maxf(f, min_frac)
	return min_frac


## FOV (06 s5.2): user base + boost + dive stretch, tau fov_tau_s; fixed at the base in reduced motion.
func _update_fov(stretch: float, dt: float) -> void:
	var base: float = clampf(fov_user_deg, _n("fov_user_min_deg"), _n("fov_user_max_deg"))
	if reduced_motion:
		fov = base
		return
	var t: float = base + (_n("fov_boost_deg") if _boost and mode == Mode.FLIGHT else 0.0) + _n("fov_dive_deg") * stretch
	fov = t if not _primed else fov + (t - fov) * (1.0 - exp(-dt / _n("fov_tau_s")))


## d* (06 s5.2): aim (MOUSE_AIM, TURRET) or the velocity-led forward, blended toward the speed-gated hover
## view (FLIGHT), then the free-look yaw about n and pitch about the view's right.
func _look_target(n: Vector3) -> Vector3:
	hover_w = 0.0
	if mode == Mode.TURRET:
		return _aim if _aim != Vector3.ZERO else _fwd
	var d: Vector3 = _aim
	if d == Vector3.ZERO:
		d = CamMath.look_target(_fwd, _v, _n("look_vel_min_mps"), _n("look_vel_blend"))
		if mode == Mode.FLIGHT:
			d = _hover_blend(n, d)
	if _fl.x != 0.0:
		d = d.rotated(n, -_fl.x)
	var right: Vector3 = d.cross(n)
	if _fl.y != 0.0 and right.length_squared() > _EPS2:
		d = d.rotated(right.normalized(), _fl.y)
	return d.normalized()


func _hover_blend(n: Vector3, d_flight: Vector3) -> Vector3:
	var pitch: float = asin(clampf(_fwd.dot(n), -1.0, 1.0))
	var slow: float = 1.0 - smoothstep(_n("hover_speed_lo_mps"), _n("hover_speed_hi_mps"), _v.length())
	hover_w = smoothstep(deg_to_rad(_n("hover_pitch_lo_deg")), deg_to_rad(_n("hover_pitch_hi_deg")), pitch) * slow
	if hover_w <= 0.0:
		return d_flight
	var belly: Vector3 = CamMath.perp(-_up, n)
	if belly.length_squared() < _EPS2:
		belly = CamMath.perp(_fwd, n)
	if belly.length_squared() < _EPS2:
		hover_w = 0.0
		return d_flight
	var dep: float = deg_to_rad(_n("hover_depression_deg"))
	var d_hover: Vector3 = (belly.normalized() * cos(dep) - n * sin(dep)).normalized()
	return Sphere.slerp_dir(d_flight, d_hover, hover_w).normalized()


func _refresh_d0() -> void:
	if mode == Mode.GROUND:
		_d0 = CameraTuning.chase_distance(_presentation, _ng("distance_m"))
	else:
		_d0 = CameraTuning.chase_distance(_presentation, _n("distance_m"))


func _ground_r(dir: Vector3) -> float:
	if ground_radius.is_valid():
		var r: float = ground_radius.call(dir)
		return r
	return Sphere.PLANET_RADIUS


## Numeric keys of `file` over `spec` (numbers only), so the per-frame reads are one typed lookup.
static func _merge(file: Dictionary, spec: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key: String in spec:
		var v: Variant = spec[key]
		if v is float or v is int:
			out[key] = CameraTuning.as_num(file, key, CameraTuning.as_num(spec, key, 0.0))
	return out


func _n(key: String) -> float:
	var f: float = _c[key]
	return f


func _nt(key: String) -> float:
	var f: float = _tur[key]
	return f


func _ng(key: String) -> float:
	var f: float = _gnd[key]
	return f
