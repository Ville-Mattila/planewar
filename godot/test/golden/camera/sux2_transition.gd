class_name Sux2Transition extends RefCounted
## UX-02 (S-UX-2) spike transition: 06 s5.4 geodesic camera move between two live endpoint poses, tuned by
## camera.json `transitions`. Reference for UX-14's TransitionPlayer, not shipped.
## Path: c(s) on the great circle locked at start (CamMath.geodesic_axis, the camera forward as the antipodal
## hint), carried along with the drift of both endpoints since the start; height CamMath.hop_height clamped so
## |P| <= R + orbit.a_max_m. Orientation: slerp in a frame transported along the same path (UX-02; world-space
## slerp tilts the horizon on long hops; `world_slerp` keeps the 06 formula for comparison). FOV linear, near ln.

enum Kind { POSSESS, RELEASE, PEEK_ON, PEEK_OFF, JUMP, SNAP }

var kind: Kind = Kind.JUMP
var duration: float = 0.0
var elapsed: float = 0.0
var reduced: bool = false
var world_slerp: bool = false
var gamma: float = 0.0                  ## camera great-circle arc of the move
var duration_arc: float = 0.0           ## arc the duration was timed by (the focus move for jumps)
var turn: float = 0.0                   ## orientation change of the move in the carried frame (radians)
var xform: Transform3D = Transform3D.IDENTITY
var fov: float = 70.0
var near: float = 0.3
var fade: float = 0.0                   ## black overlay alpha (reduced motion only)
var ground_radius: Callable = Callable()
var turn_floor_on: bool = true          ## tests turn the turn_rate_max_dps floor off for the 06-table control
var possess_turn_floor: bool = false    ## R0 A-177 A/B: POSSESS takes the turn floor, clamped to possess_max_s

var _tr: Dictionary = {}
var _a_max: float = 14000.0
var _c0: Vector3 = Vector3.RIGHT
var _c1: Vector3 = Vector3.RIGHT
var _axis: Vector3 = Vector3.UP
var _active: bool = false
var _has_q: bool = false
var _qa_prev: Quaternion = Quaternion.IDENTITY
var _qb_prev: Quaternion = Quaternion.IDENTITY


func setup(t: Sux2Tuning) -> void:
	_tr = t.section("transitions")
	possess_turn_floor = Sux2Tuning.as_flag(_tr, "possess_turn_floor")
	_a_max = t.num("orbit", "a_max_m")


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
	if not reduced and turn_floor_on and k != Kind.POSSESS:
		duration = maxf(duration, turn_floor(k, turn))
	elif not reduced and turn_floor_on and possess_turn_floor:
		duration = minf(maxf(duration, turn_floor(k, turn)), _num("possess_max_s"))
	elapsed = 0.0
	_active = true
	_has_q = false


## Advance by dt with the endpoints as they are this frame; fov0/fov1 are the endpoint FOVs.
func step(dt: float, from: Transform3D, to: Transform3D, fov0: float, fov1: float) -> void:
	if not _active:
		return
	elapsed += dt
	var u: float = progress()
	if reduced:
		var cut: bool = u >= 0.5
		xform = to if cut else from
		fov = fov1 if cut else fov0
		near = _near_of(xform.origin)
		fade = _num("reduced_motion_black") * (1.0 - absf(2.0 * u - 1.0))
	else:
		_blend(u, from, to, fov0, fov1)
		fade = 0.0
	if u >= 1.0:
		_active = false
		fade = 0.0


func _blend(u: float, from: Transform3D, to: Transform3D, fov0: float, fov1: float) -> void:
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
	xform = Transform3D(Basis(q.normalized()), c * (g + maxf(hg, _num("hop_floor_m"))))
	fov = lerpf(fov0, fov1, s)
	near = CamMath.near_lerp(_near_of(from.origin), _near_of(to.origin), s)


## Slerp without the per-frame shortest-path choice: the hemisphere is chosen once at the start and each
## endpoint keeps its sign from frame to frame, so a moving endpoint near a 180 deg turn cannot switch the
## turn direction mid-move (a one-frame flip the plain slerp produced in the UX-02 reversed-possess case).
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


## UX-02 comfort floor: the shortest duration whose peak orientation rate (easing peak slope / (1 - lag) x turn
## / T) stays at transitions.turn_rate_max_dps. POSSESS keeps 01's fixed 0.5 s unless possess_turn_floor
## (R0 A-177 A/B switch) is on; then it takes the floor clamped to possess_max_s.
func turn_floor(k: Kind, turn_rad: float) -> float:
	var peak: float = 3.0 if k == Kind.SNAP else (1.5 if (k == Kind.PEEK_ON or k == Kind.PEEK_OFF) else 1.875)
	return peak / (1.0 - _num("orientation_lag")) * turn_rad / deg_to_rad(_num("turn_rate_max_dps"))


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
	return CamMath.near_plane(p.length() - _ground_r(p))


func _ground_r(dir: Vector3) -> float:
	if ground_radius.is_valid():
		var r: float = ground_radius.call(dir)
		return r
	return Sphere.PLANET_RADIUS


func _num(key: String) -> float:
	return Sux2Tuning.as_num(_tr, key)
