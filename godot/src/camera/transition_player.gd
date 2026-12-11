class_name TransitionPlayer extends RefCounted
## UX-14, 06 s5.4: the geodesic camera move between two live endpoint poses, tuned by camera.json `transitions`
## (ported from the UX-02 spike). Time-stepped, no Nodes or signals; the rig passes both endpoints every frame.
## Path: c(s) on the great circle locked at start (CamMath.geodesic_axis, camera forward as the antipodal hint),
## carried with the drift of both endpoints; height CamMath.hop_height clamped to |P| <= R + orbit.a_max_m.
## Orientation: slerp in a frame transported along that path, the hemisphere chosen once per move. FOV linear,
## near ln (NearFarPolicy). Reduced motion: 0.2 s, fade to `reduced_motion_black` at the midpoint, cut, no floor.
## Input is never gated on the end of a transition (01 s4.4, R0 A-177): this class has no input surface.

enum Kind { POSSESS, RELEASE, PEEK_ON, PEEK_OFF, JUMP, SNAP, REVERSE }   ## append-only; REVERSE = rejected possess

const SPEC_DEFAULTS: Dictionary = {
	"possess_s": 0.5, "possess_max_s": 0.8, "release_s": 0.6, "peek_s": 0.3, "jump_base_s": 0.4,
	"jump_per_90deg_s": 0.3, "jump_max_s": 1.0, "snap_s": 0.35, "reduced_motion_s": 0.2, "reduced_motion_black": 0.6,
	"orientation_lag": 0.2, "turn_rate_max_dps": 540.0, "orientation_rate_max_dps": 600.0, "reverse_min_s": 0.1,
	"rate_settle_max_s": 1.0, "hop_k": 0.5, "hop_floor_m": 2.0, "a_max_m": 14000.0,
}
const SETTLE_RAD: float = 1e-4    ## residual orientation lag below which a rate-limited move is finished

var kind: Kind = Kind.JUMP
var duration: float = 0.0
var elapsed: float = 0.0
var reduced: bool = false
var world_slerp: bool = false           ## tests: the 06 world-space slerp control
var gamma: float = 0.0                  ## camera great-circle arc of the move
var duration_arc: float = 0.0           ## arc the duration was timed by (the focus move for jumps)
var turn: float = 0.0                   ## orientation change of the move in the carried frame (radians)
var xform: Transform3D = Transform3D.IDENTITY
var fov: float = 70.0
var near: float = 0.3
var fade: float = 0.0                   ## black overlay alpha (reduced motion only)
var ground_radius: Callable = Callable()
var near_far: NearFarPolicy = NearFarPolicy.new()
var turn_floor_on: bool = true          ## tests turn the turn_rate_max_dps floor off for the 06-table control
var possess_turn_floor: bool = false    ## R0 A-177-a: POSSESS takes the turn floor, clamped to possess_max_s
var rate_limit_on: bool = true          ## tests turn the orientation rate cap off for the control
var orientation_rate_max_dps: float = 600.0   ## combined orientation rate never above this (plus the move's own)

var _tr: Dictionary = {}
var _a_max: float = 14000.0
var _c0: Vector3 = Vector3.RIGHT
var _c1: Vector3 = Vector3.RIGHT
var _axis: Vector3 = Vector3.UP
var _active: bool = false
var _has_q: bool = false
var _qa_prev: Quaternion = Quaternion.IDENTITY
var _qb_prev: Quaternion = Quaternion.IDENTITY
var _q_out: Quaternion = Quaternion.IDENTITY
var _cap_rad: float = 0.0
var _reverse_s: float = 0.0


func _init(tuning: CameraTuning = null) -> void:
	configure(tuning if tuning != null else CameraTuning.new())


func configure(tuning: CameraTuning) -> void:
	_tr = tuning.section("transitions")
	possess_turn_floor = CameraTuning.as_flag(_tr, "possess_turn_floor", false)
	_a_max = tuning.num("orbit", "a_max_m", SPEC_DEFAULTS["a_max_m"])
	orientation_rate_max_dps = _num("orientation_rate_max_dps")
	near_far.configure(tuning)


func is_active() -> bool:
	return _active


func progress() -> float:
	return clampf(elapsed / maxf(duration, 1e-6), 0.0, 1.0)


## Duration per 06 s5.4 for `k`; `arc` = great-circle angle of the move (radians), used by JUMP.
func duration_for(k: Kind, arc: float) -> float:
	if reduced:
		return _num("reduced_motion_s")
	match k:
		Kind.POSSESS:
			return _num("possess_s")
		Kind.RELEASE:
			return _num("release_s")
		Kind.PEEK_ON, Kind.PEEK_OFF:
			return _num("peek_s")
		Kind.SNAP:
			return _num("snap_s")
		Kind.REVERSE:
			return maxf(_reverse_s, _num("reverse_min_s"))
	return minf(_num("jump_base_s") + _num("jump_per_90deg_s") * arc / (PI * 0.5), _num("jump_max_s"))


## `arc` = the great-circle angle 06 s5.4 times jumps by (the focus move); < 0 uses the camera's own arc.
func start(k: Kind, from: Transform3D, to: Transform3D, arc: float = -1.0) -> void:
	kind = k
	_c0 = from.origin.normalized()
	_c1 = to.origin.normalized()
	gamma = _c0.angle_to(_c1)
	_axis = CamMath.geodesic_axis(_c0, _c1, -from.basis.z)
	duration_arc = arc if arc >= 0.0 else gamma
	var carry: Quaternion = Quaternion(_axis, gamma)
	turn = from.basis.get_rotation_quaternion().angle_to(carry.inverse() * to.basis.get_rotation_quaternion())
	duration = duration_for(k, duration_arc)
	var floored: bool = k != Kind.POSSESS and k != Kind.REVERSE
	if not reduced and turn_floor_on and floored:
		duration = maxf(duration, turn_floor(k, turn))
	elif not reduced and turn_floor_on and possess_turn_floor and k == Kind.POSSESS:
		duration = minf(maxf(duration, turn_floor(k, turn)), _num("possess_max_s"))
	_cap_rad = _rate_cap(k, turn)
	elapsed = 0.0
	_active = true
	_has_q = false
	_q_out = from.basis.get_rotation_quaternion()
	xform = from


## Rejected possess (06 s5.4): the move plays back from where it is (`from`, the pose it reached) to `to`, the
## pose it left, in the time it had run (>= reverse_min_s, <= the possess move's own duration). Acts only on an
## active POSSESS. The rig shows the reason toast.
func reverse(from: Transform3D, to: Transform3D) -> void:
	if not _active or kind != Kind.POSSESS:
		return
	_reverse_s = clampf(elapsed, _num("reverse_min_s"), duration)
	start(Kind.REVERSE, from, to)


## Advance by dt with the endpoints as they are this frame; fov0/fov1 are the endpoint FOVs.
func step(dt: float, from: Transform3D, to: Transform3D, fov0: float, fov1: float) -> void:
	if not _active:
		return
	elapsed += dt
	var u: float = progress()
	var done: bool = u >= 1.0
	if reduced:
		var cut: bool = u >= 0.5
		xform = to if cut else from
		fov = fov1 if cut else fov0
		near = _near_of(xform.origin)
		fade = _num("reduced_motion_black") * (1.0 - absf(2.0 * u - 1.0))
	else:
		var lag: float = _blend(u, dt, from, to, fov0, fov1)
		fade = 0.0
		# On the rate_settle_max_s timeout the orientation snaps to the target in one frame: the accepted bound.
		# A rate-limited move (a compass slew under way) may still trail its target: keep going, bounded.
		done = done and (lag <= SETTLE_RAD or elapsed >= duration + _num("rate_settle_max_s"))
		if done:
			xform = Transform3D(to.basis, xform.origin)
	if done:
		_active = false
		fade = 0.0


func _blend(u: float, dt: float, from: Transform3D, to: Transform3D, fov0: float, fov1: float) -> float:
	var s: float = ease_of(kind, u)
	var lag: float = _num("orientation_lag")
	var s_q: float = ease_of(kind, clampf((u - lag) / (1.0 - lag), 0.0, 1.0))
	var c0n: Vector3 = from.origin.normalized()
	var c1n: Vector3 = to.origin.normalized()
	var d0: Quaternion = Sphere.transport(_c0, c0n)
	var d1: Quaternion = Sphere.transport(_c1, c1n)
	var m: Quaternion = _carry(d0, d1, s)
	var c: Vector3 = (m * _c0).normalized()
	var h0: float = from.origin.length() - _ground_r(c0n)
	var h1: float = to.origin.length() - _ground_r(c1n)
	var g: float = _ground_r(c)
	var hg: float = minf(CamMath.hop_height(h0, h1, gamma, s, _num("hop_k")), Sphere.PLANET_RADIUS + _a_max - g)
	var q0: Quaternion = from.basis.get_rotation_quaternion()
	var q1: Quaternion = to.basis.get_rotation_quaternion()
	var q: Quaternion
	if world_slerp:
		q = q0.slerp(q1, s_q)
	else:
		q = m * _carried_slerp(_carry(d0, d1, 0.0).inverse() * q0, _carry(d0, d1, 1.0).inverse() * q1, s_q)
	q = q.normalized()
	var q_lim: Quaternion = _limit(q, dt)
	xform = Transform3D(Basis(q_lim), c * (g + maxf(hg, _num("hop_floor_m"))))
	fov = lerpf(fov0, fov1, s)
	near = CamMath.near_lerp(_near_of(from.origin), _near_of(to.origin), s)
	return q_lim.angle_to(q)


## Orientation rate cap (the compass-slew rule, R0 A-177): the move's own peak rate plus the allowance
## (orientation_rate_max_dps - turn_rate_max_dps), never below orientation_rate_max_dps.
func _rate_cap(k: Kind, turn_rad: float) -> float:
	var allowance: float = maxf(orientation_rate_max_dps - _num("turn_rate_max_dps"), 0.0)
	var own: float = _peak_slope(k) / (1.0 - _num("orientation_lag")) * turn_rad / maxf(duration, 1e-6)
	return maxf(deg_to_rad(orientation_rate_max_dps), own + deg_to_rad(allowance))


func _limit(q: Quaternion, dt: float) -> Quaternion:
	var out: Quaternion = q
	if rate_limit_on and dt > 0.0:
		var step_a: float = _q_out.angle_to(q)
		var lim: float = _cap_rad * dt
		if step_a > lim:
			out = _q_out.slerp(q, lim / step_a)
	_q_out = out
	return out


## Slerp without the per-frame shortest-path choice: the hemisphere is chosen once at the start and each
## endpoint keeps its sign from frame to frame, so a moving endpoint near a 180 deg turn cannot switch the
## turn direction mid-move.
func _carried_slerp(qa_in: Quaternion, qb_in: Quaternion, t: float) -> Quaternion:
	var qa: Quaternion = qa_in
	var qb: Quaternion = qb_in
	if _has_q:
		if qa.dot(_qa_prev) < 0.0:
			qa = -qa
		if qb.dot(_qb_prev) < 0.0:
			qb = -qb
	elif qa.dot(qb) < 0.0:
		qb = -qb
	_has_q = true
	_qa_prev = qa
	_qb_prev = qb
	return qa.slerpni(qb, t)


## M(s) = D1^s D0^(1-s) R(axis, s gamma): carries the locked start direction to c(s); M(0) c0 = c0 now,
## M(1) c0 = c1 now.
func _carry(d0: Quaternion, d1: Quaternion, s: float) -> Quaternion:
	var r: Quaternion = Quaternion(_axis, s * gamma)
	var a: Quaternion = Quaternion.IDENTITY.slerp(d0, 1.0 - s)
	var b: Quaternion = Quaternion.IDENTITY.slerp(d1, s)
	return b * a * r


## Turn-rate floor (UX-02): the shortest duration whose peak orientation rate (easing peak slope / (1 - lag) x
## turn / T) stays at transitions.turn_rate_max_dps. POSSESS keeps 01's fixed 0.5 s unless possess_turn_floor.
func turn_floor(k: Kind, turn_rad: float) -> float:
	return _peak_slope(k) / (1.0 - _num("orientation_lag")) * turn_rad / deg_to_rad(_num("turn_rate_max_dps"))


## Peak slope of the easing: ease-out cubic 3, smoothstep 1.5, smootherstep 1.875.
static func _peak_slope(k: Kind) -> float:
	if k == Kind.SNAP:
		return 3.0
	return 1.5 if (k == Kind.PEEK_ON or k == Kind.PEEK_OFF) else 1.875


## Easing per 06 s5.4: smootherstep (possess, release, jumps), smoothstep (peek), ease-out cubic (snap).
static func ease_of(k: Kind, u: float) -> float:
	var c: float = clampf(u, 0.0, 1.0)
	match k:
		Kind.PEEK_ON, Kind.PEEK_OFF:
			return smoothstep(0.0, 1.0, c)
		Kind.SNAP:
			return 1.0 - pow(1.0 - c, 3.0)
	return CamMath.smootherstep(c)


func _near_of(p: Vector3) -> float:
	return near_far.planes(NearFarPolicy.TIER_ANY, p.length() - _ground_r(p.normalized())).x


func _ground_r(dir: Vector3) -> float:
	if ground_radius.is_valid():
		var r: float = ground_radius.call(dir)
		return r
	return Sphere.PLANET_RADIUS


func _num(key: String) -> float:
	var fallback: float = SPEC_DEFAULTS[key]
	return CameraTuning.as_num(_tr, key, fallback)
