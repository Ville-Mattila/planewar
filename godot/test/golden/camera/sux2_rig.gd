class_name Sux2Rig extends RefCounted
## UX-02 (S-UX-2) spike rig: Chase (ChaseController since UX-11), Tactical/Commander (OrbitController, UX-13) and every 06 s5.4
## transition (TransitionPlayer) driven from one ship pose per frame. Pure and time-stepped like OrbitController,
## so the headless tests and the flyable scene run the same code. Near plane: the default NearFarPolicy
## (CamMath.near_plane of the camera height above ground, 06 s5.5); far CamMath.FAR_PLANE. Not shipped.

enum Tier { CHASE, TACTICAL, COMMANDER }
enum Src { CHASE, ORBIT, FROZEN }

var tier: Tier = Tier.TACTICAL
var peeking: bool = false
var chase: ChaseController = ChaseController.new()
var orbit: OrbitController = OrbitController.new()
var tr: TransitionPlayer = TransitionPlayer.new()
var xform: Transform3D = Transform3D.IDENTITY
var fov: float = 70.0
var near: float = 0.3
var fade: float = 0.0
var ground_radius: Callable = Callable()

var _t: Sux2Tuning
var _orbit_fov: float = 70.0
var _src_from: Src = Src.ORBIT
var _src_to: Src = Src.ORBIT
var _frozen: Transform3D = Transform3D.IDENTITY
var _frozen_fov: float = 70.0
var _ship_p: Vector3 = Vector3.ZERO
var _ship_fwd: Vector3 = Vector3.FORWARD
var _ship_up: Vector3 = Vector3.UP
var _ship_v: Vector3 = Vector3.ZERO
var _boost: bool = false


func setup(t: Sux2Tuning, v_cruise: float, v_dive: float, ground: Callable) -> void:
	_t = t
	ground_radius = ground
	chase.configure(CameraTuning.from_dict(t.data))
	chase.set_ship(v_cruise, v_dive)
	chase.ground_radius = ground
	tr = TransitionPlayer.new(CameraTuning.from_dict(t.data))
	tr.ground_radius = ground
	_orbit_fov = t.num("chase", "fov_deg")


func set_reduced_motion(on: bool) -> void:
	tr.reduced = on


## The followed ship this frame (render-interpolated pose).
func set_ship(p: Vector3, fwd: Vector3, up: Vector3, v: Vector3, boosting: bool) -> void:
	_ship_p = p
	_ship_fwd = fwd
	_ship_up = up
	_ship_v = v
	_boost = boosting


func _gh(dir: Vector3) -> float:
	var r: float = Sphere.PLANET_RADIUS
	if ground_radius.is_valid():
		r = ground_radius.call(dir)
	return r - Sphere.PLANET_RADIUS


## Hard start in an orbit tier focused on `dir` (match start: north up, home altitude).
func start_orbit(dir: Vector3, altitude: float) -> void:
	orbit.ground_h = _gh(dir)
	orbit.set_focus(dir, OrbitMath.north_heading(dir.normalized()), altitude)
	tier = Tier.TACTICAL if OrbitMath.is_tactical(altitude) else Tier.COMMANDER
	peeking = false
	xform = orbit.pose()


func start_chase() -> void:
	chase.reset()
	tier = Tier.CHASE
	peeking = false


## Possess (any tier -> Chase, 0.5 s).
func possess() -> void:
	chase.follow(_ship_p, _ship_fwd, _ship_up, _ship_v, _boost)
	chase.update(0.0)
	_begin(TransitionPlayer.Kind.POSSESS, Src.FROZEN if tr.is_active() else Src.ORBIT, Src.CHASE)
	tier = Tier.CHASE
	peeking = false


## Rejected possess (06 s5.4): the move plays back from where it is to the orbit pose it left.
func reject_possess() -> void:
	if not tr.is_active():
		return
	_freeze()
	_src_from = Src.FROZEN
	_src_to = Src.ORBIT
	tr.reverse(_frozen, orbit.pose())
	tier = Tier.TACTICAL if OrbitMath.is_tactical(orbit.altitude()) else Tier.COMMANDER


## Release (Chase -> Tactical, 0.6 s): ship ground point, ship heading, release_agl_m above ground.
func release() -> void:
	var dir: Vector3 = _ship_p.normalized()
	orbit.ground_h = _gh(dir)
	orbit.set_focus(dir, _heading_of(dir), orbit.ground_h + _t.num("orbit", "release_agl_m"))
	orbit.follow(dir, false)
	_begin(TransitionPlayer.Kind.RELEASE, Src.CHASE, Src.ORBIT)
	tier = Tier.TACTICAL
	peeking = false


## Peek (Commander overlay while flying, 0.3 s each way).
func peek(on: bool) -> void:
	if tier != Tier.CHASE or on == peeking:
		return
	peeking = on
	if on:
		var dir: Vector3 = _ship_p.normalized()
		orbit.ground_h = _gh(dir)
		orbit.set_focus(dir, _heading_of(dir), _t.num("orbit", "peek_altitude_m"))
		_begin(TransitionPlayer.Kind.PEEK_ON, Src.CHASE, Src.ORBIT)
	else:
		_begin(TransitionPlayer.Kind.PEEK_OFF, Src.ORBIT, Src.CHASE)


## Alert / group jump (orbit tiers): altitude max(alert_altitude_m, current if Tactical), heading transported.
func jump(dir: Vector3) -> void:
	if tier == Tier.CHASE:
		return
	var a: float = orbit.altitude()
	var alt: float = maxf(_t.num("orbit", "alert_altitude_m"), a if OrbitMath.is_tactical(a) else 0.0)
	_refocus(dir.normalized(), OrbitMath.transport_heading(orbit.h, orbit.d_f, dir.normalized()), alt)


## Home: own Core, north up, home_altitude_m.
func home(core_dir: Vector3) -> void:
	if tier == Tier.CHASE:
		return
	_refocus(core_dir.normalized(), OrbitMath.north_heading(core_dir.normalized()), _t.num("orbit", "home_altitude_m"))


## Tactical <-> Commander snap (0.35 s ease-out cubic on ln A): to `altitude` at the current focus.
func snap(altitude: float) -> void:
	if tier == Tier.CHASE:
		return
	_freeze()
	orbit.set_focus(orbit.d_f, orbit.h, altitude)
	tier = Tier.TACTICAL if OrbitMath.is_tactical(altitude) else Tier.COMMANDER
	_begin(TransitionPlayer.Kind.SNAP, Src.FROZEN, Src.ORBIT)


func _refocus(dir: Vector3, heading: Vector3, alt: float) -> void:
	_freeze()
	var arc: float = orbit.d_f.angle_to(dir)
	orbit.ground_h = _gh(dir)
	orbit.set_focus(dir, heading, alt)
	_begin(TransitionPlayer.Kind.JUMP, Src.FROZEN, Src.ORBIT, arc)


func _freeze() -> void:
	_frozen = xform
	_frozen_fov = fov


func _heading_of(dir: Vector3) -> Vector3:
	var hd: Vector3 = CamMath.perp(_ship_fwd, dir)
	if hd.length_squared() < 1e-6:
		hd = CamMath.perp(-_ship_up, dir)
	if hd.length_squared() < 1e-6:
		return OrbitMath.north_heading(dir)
	return hd.normalized()


func _begin(k: TransitionPlayer.Kind, from: Src, to: Src, arc: float = -1.0) -> void:
	var src: Src = from
	if src == Src.FROZEN or tr.is_active():
		if src != Src.FROZEN:
			_freeze()
		src = Src.FROZEN
	_src_from = src
	_src_to = to
	tr.start(k, _pose_of(src), _pose_of(to), arc)


func _pose_of(src: Src) -> Transform3D:
	match src:
		Src.CHASE:
			return chase.xform
		Src.ORBIT:
			return orbit.pose()
	return _frozen


func _fov_of(src: Src) -> float:
	match src:
		Src.CHASE:
			return chase.fov
		Src.ORBIT:
			return _orbit_fov
	return _frozen_fov


## Advance one render frame: both controllers always run (endpoints move), then the transition or the tier.
func update(dt: float) -> void:
	chase.follow(_ship_p, _ship_fwd, _ship_up, _ship_v, _boost)
	chase.update(dt)
	if tier != Tier.CHASE or peeking or tr.is_active():
		if peeking or tier == Tier.CHASE:
			orbit.follow(_ship_p.normalized(), true)
		orbit.ground_h = _gh(orbit.d_f)
		orbit.update(dt)
	if tr.is_active():
		tr.step(dt, _pose_of(_src_from), _pose_of(_src_to), _fov_of(_src_from), _fov_of(_src_to))
		xform = tr.xform
		fov = tr.fov
		near = tr.near
		fade = tr.fade
		return
	fade = 0.0
	var src: Src = Src.ORBIT if (tier != Tier.CHASE or peeking) else Src.CHASE
	xform = _pose_of(src)
	fov = _fov_of(src)
	near = tr.near_far.planes(NearFarPolicy.TIER_ANY, xform.origin.length() - Sphere.PLANET_RADIUS - _gh(xform.origin)).x
