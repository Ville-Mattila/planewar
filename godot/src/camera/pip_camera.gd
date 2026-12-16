class_name PipCamera extends RefCounted
## UX-15, 06 s5.6: the picture-in-picture camera state. Targets: HOME (own Core, default), LAST_ALERT (`alert_s`, then back to
## the previous target) and PINNED (from the selection bar). The 3D pose is the orbit pose (`OrbitMath.pose`) at `altitude_m`
## and `theta_deg` over the target, heading north-up. Chase taps cycle the targets (`cycle`); the border flashes `flash_hz`
## for `flash_s` when a P0/P1 alert lies within `cell_radius_m` of the focus (`on_alert`). Time-stepped, no Nodes, no sim reads.
## Numbers: `content/ui/camera.json` `pip`.

enum Target { HOME, LAST_ALERT, PINNED }

const SPEC_DEFAULTS: Dictionary = {
	"altitude_m": 700.0, "theta_deg": 55.0, "alert_s": 10.0, "flash_hz": 2.0, "flash_s": 3.0,
	"flash_priority_max": 1.0, "cell_radius_m": 1500.0,
}

var target: Target = Target.HOME
var reduced_motion: bool = false          ## A11Y-09: a flashing border is lit steadily instead
var altitude_m: float = 700.0
var theta_deg: float = 55.0
var alert_s: float = 10.0
var flash_hz: float = 2.0
var flash_s: float = 3.0
var flash_priority_max: int = 1
var cell_radius_m: float = 1500.0

var _home: Vector3 = Vector3.RIGHT
var _alert: Vector3 = Vector3.ZERO
var _pinned: Vector3 = Vector3.ZERO
var _back: Target = Target.HOME          ## where LAST_ALERT returns to
var _alert_left: float = 0.0
var _flash_left: float = 0.0
var _flash_t: float = 0.0


func _init(tuning: CameraTuning = null) -> void:
	if tuning != null:
		configure(tuning)


func configure(tuning: CameraTuning) -> void:
	var s: Dictionary = tuning.section("pip")
	altitude_m = CameraTuning.as_num(s, "altitude_m", SPEC_DEFAULTS["altitude_m"])
	theta_deg = CameraTuning.as_num(s, "theta_deg", SPEC_DEFAULTS["theta_deg"])
	alert_s = CameraTuning.as_num(s, "alert_s", SPEC_DEFAULTS["alert_s"])
	flash_hz = CameraTuning.as_num(s, "flash_hz", SPEC_DEFAULTS["flash_hz"])
	flash_s = CameraTuning.as_num(s, "flash_s", SPEC_DEFAULTS["flash_s"])
	flash_priority_max = roundi(CameraTuning.as_num(s, "flash_priority_max", SPEC_DEFAULTS["flash_priority_max"]))
	cell_radius_m = CameraTuning.as_num(s, "cell_radius_m", SPEC_DEFAULTS["cell_radius_m"])


## The own Core's direction (any length; zero is ignored).
func set_home(pos: Vector3) -> void:
	if pos.length_squared() > 0.0:
		_home = pos.normalized()


## Pins the target the selection bar named; zero unpins (and leaves PINNED when it was showing).
func pin(pos: Vector3) -> void:
	if pos.length_squared() <= 0.0:
		_pinned = Vector3.ZERO
		if target == Target.PINNED:
			target = Target.HOME
		return
	_pinned = pos.normalized()
	target = Target.PINNED


## An alert row was tapped in Chase (MatchUiHost.pip_requested): LAST_ALERT for `seconds` (<= 0: `alert_s`), then back.
func show_alert(pos: Vector3, seconds: float = 0.0) -> void:
	if pos.length_squared() <= 0.0:
		return
	if target != Target.LAST_ALERT:
		_back = target
	_alert = pos.normalized()
	_alert_left = seconds if seconds > 0.0 else alert_s
	target = Target.LAST_ALERT


func has_pinned() -> bool:
	return _pinned.length_squared() > 0.0


func alert_remaining() -> float:
	return _alert_left if target == Target.LAST_ALERT else 0.0


## Chase tap (06 s5.6): the next available target in HOME -> LAST_ALERT -> PINNED order.
func cycle() -> Target:
	var order: Array[Target] = [Target.HOME, Target.LAST_ALERT, Target.PINNED]
	var i: int = order.find(target)
	for step: int in range(1, order.size() + 1):
		var t: Target = order[(i + step) % order.size()]
		if _available(t):
			if t == Target.LAST_ALERT and target != Target.LAST_ALERT:
				_back = target
			target = t
			break
	return target


func _available(t: Target) -> bool:
	match t:
		Target.LAST_ALERT:
			return _alert_left > 0.0
		Target.PINNED:
			return has_pinned()
	return true


## Unit direction of the current target.
func focus_dir() -> Vector3:
	match target:
		Target.LAST_ALERT:
			return _alert
		Target.PINNED:
			return _pinned
	return _home


## A P0/P1 alert at `pos`: the border flashes when it lies within `cell_radius_m` of the focus (06 s5.6).
func on_alert(pos: Vector3, priority: int) -> bool:
	if priority > flash_priority_max or not covers(pos):
		return false
	_flash_left = flash_s
	_flash_t = 0.0
	return true


## True when `pos` (any length) is within `cell_radius_m` of the focus along the ground.
func covers(pos: Vector3) -> bool:
	if pos.length_squared() <= 0.0:
		return false
	return focus_dir().angle_to(pos.normalized()) * Sphere.PLANET_RADIUS <= cell_radius_m


func update(dt: float) -> void:
	if target == Target.LAST_ALERT:
		_alert_left -= dt
		if _alert_left <= 0.0:
			_alert_left = 0.0
			target = _back if _available(_back) else Target.HOME
	if _flash_left > 0.0:
		_flash_left = maxf(_flash_left - dt, 0.0)
		_flash_t += dt


func is_flashing() -> bool:
	return _flash_left > 0.0


## Border lit now: a 2 Hz square wave while flashing, steadily lit in reduced motion, dark otherwise.
func flash_lit() -> bool:
	if _flash_left <= 0.0:
		return false
	if reduced_motion:
		return true
	return fmod(_flash_t * flash_hz * 2.0, 2.0) < 1.0


## The orbit pose over the focus; `ground_h` is the terrain height above the datum there (0 = datum). The camera sits at
## `altitude_m` above the datum, raised to `OrbitMath.altitude_min` (ground + 200 m) over high ground.
func pose(ground_h: float = 0.0) -> Transform3D:
	var d: Vector3 = focus_dir()
	var a: float = maxf(altitude_m, OrbitMath.altitude_min(ground_h))
	return OrbitMath.pose(d, OrbitMath.north_heading(d), Sphere.PLANET_RADIUS + ground_h, a, deg_to_rad(theta_deg))
