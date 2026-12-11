class_name DeathCam extends RefCounted
## UX-14, 06 s5.2: the death cam. Freezes the look on the wreck and orbits it at `chase.death.orbit_m` at
## `orbit_dps` for `hold_s`, then `is_done()` is true and the UI shows the chooser (06 s7.6); the camera keeps
## orbiting until the caller leaves. Continuous with the Chase camera it replaces: the offset starts at the Chase
## camera's own, closes to the orbit radius with the Chase spring, and the up turns at no more than `up_rate_max`
## (CamMath.roll_toward). Reduced motion holds still (no orbit). Never below `clearance_m` above the ground.
## Pure and time-stepped; reads camera.json `chase` and `chase/death` through CameraTuning.

const SPEC_DEATH: Dictionary = {"orbit_m": 40.0, "orbit_dps": 10.0, "hold_s": 1.5}

var xform: Transform3D = Transform3D.IDENTITY
var reduced_motion: bool = false
var ground_radius: Callable = Callable()          ## (dir: Vector3) -> ground distance from the moon centre

var _death: Dictionary = {}
var _omega: float = ChaseController.SPEC_DEFAULTS["spring_omega"]
var _clearance: float = ChaseController.SPEC_DEFAULTS["clearance_m"]
var _up_rate: float = deg_to_rad(ChaseController.SPEC_DEFAULTS["up_rate_max_dps"])   ## rad/s
var _wreck: Vector3 = Vector3.ZERO
var _off: Vector3 = Vector3.BACK
var _off_vel: Vector3 = Vector3.ZERO
var _up: Vector3 = Vector3.UP
var _elapsed: float = 0.0
var _active: bool = false


func _init(tuning: CameraTuning = null) -> void:
	configure(tuning if tuning != null else CameraTuning.new())


func configure(tuning: CameraTuning) -> void:
	_death = tuning.section("chase/death")
	var chase: Dictionary = tuning.section("chase")
	_omega = CameraTuning.as_num(chase, "spring_omega", ChaseController.SPEC_DEFAULTS["spring_omega"])
	_clearance = CameraTuning.as_num(chase, "clearance_m", ChaseController.SPEC_DEFAULTS["clearance_m"])
	_up_rate = deg_to_rad(CameraTuning.as_num(chase, "up_rate_max_dps", ChaseController.SPEC_DEFAULTS["up_rate_max_dps"]))


## Start on the wreck at `wreck` (world position) from the Chase camera's last pose `cam`.
func begin(wreck: Vector3, cam: Transform3D) -> void:
	_wreck = wreck
	_off = cam.origin - wreck
	if _off.length_squared() < 1e-6:
		_off = cam.basis.z * orbit_m()
	_off_vel = Vector3.ZERO
	_up = cam.basis.y
	_elapsed = 0.0
	_active = true
	xform = cam


func is_active() -> bool:
	return _active


## True once the hold is over: the chooser may show (06 s7.6).
func is_done() -> bool:
	return _active and _elapsed >= hold_s()


func end() -> void:
	_active = false


func orbit_m() -> float:
	return CameraTuning.as_num(_death, "orbit_m", SPEC_DEATH["orbit_m"])


func hold_s() -> float:
	return CameraTuning.as_num(_death, "hold_s", SPEC_DEATH["hold_s"])


func orbit_rate() -> float:
	return deg_to_rad(CameraTuning.as_num(_death, "orbit_dps", SPEC_DEATH["orbit_dps"]))


func update(dt: float) -> void:
	if not _active:
		return
	_elapsed += dt
	var n: Vector3 = _wreck.normalized()
	var rate: float = 0.0 if reduced_motion else orbit_rate()
	_off = _off.rotated(n, rate * dt)
	var horiz: Vector3 = CamMath.perp(_off, n)
	var height: float = _off.dot(n)
	var want_len: float = orbit_m()
	var tgt: Vector3 = n * signf(height) * want_len
	if horiz.length_squared() > 1e-6 and absf(height) < want_len:
		# Keep the camera's elevation, close the arm to the orbit radius.
		tgt = horiz.normalized() * sqrt(want_len * want_len - height * height) + n * height
	var r: PackedVector3Array = CamMath.crit_damp(_off, _off_vel, tgt, _omega, dt)
	_off = r[0]
	_off_vel = r[1]
	_place(dt, n)


func _place(dt: float, n: Vector3) -> void:
	var pos: Vector3 = _wreck + _off
	var floor_r: float = _ground_r(pos) + _clearance
	if pos.length() < floor_r:
		pos = pos.normalized() * floor_r
	var d: Vector3 = (_wreck - pos)
	if d.length_squared() < 1e-6:
		return
	d = d.normalized()
	_up = CamMath.roll_toward(_up, n, d, _up_rate * dt, 0.0)
	xform = Transform3D(CamMath.view_basis(d, _up), pos)


func _ground_r(p: Vector3) -> float:
	if ground_radius.is_valid():
		var r: float = ground_radius.call(p.normalized())
		return r
	return Sphere.PLANET_RADIUS
