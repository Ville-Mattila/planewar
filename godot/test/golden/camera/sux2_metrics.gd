class_name Sux2Metrics extends RefCounted
## UX-02 (S-UX-2) acceptance metrics over a stream of camera poses: NaN, basis orthonormality, flips, rotation
## and roll rates, clearance and the ADR-03 radius bound. A "flip" is a frame whose camera up turns by more
## than FLIP_DEG (a discontinuity: the uncapped 06 formula reverses the up by ~178 deg in one frame); a "fast"
## frame rotates the camera by more than FAST_DEG about any axis (600 deg/s at 60 fps: a whip-pan, the comfort
## metric; the capped chase roll is up_rate_max_dps / fps = 5 deg). Roll = up turn about the view axis.

const FLIP_DEG: float = 30.0
const FAST_DEG: float = 10.0

var frames: int = 0
var nan_frames: int = 0
var max_ortho_err: float = 0.0
var flips: int = 0
var fast_frames: int = 0
var max_rot_deg: float = 0.0          ## largest frame-to-frame basis rotation
var max_up_deg: float = 0.0           ## largest frame-to-frame camera-up turn
var last_rot_deg: float = 0.0
var max_roll_dps: float = 0.0
var max_rot_dps: float = 0.0
var min_agl: float = INF
var max_radius: float = 0.0
var max_horizon_roll_deg: float = 0.0 ## |roll of the camera up vs the local vertical| (head-up views only)

var _has_prev: bool = false
var _prev: Basis = Basis.IDENTITY


func add(x: Transform3D, ground_r: float, dt: float) -> void:
	frames += 1
	var b: Basis = x.basis
	if _is_nan(x.origin) or _is_nan(b.x) or _is_nan(b.y) or _is_nan(b.z):
		nan_frames += 1
		return
	max_ortho_err = maxf(max_ortho_err, _ortho_err(b))
	min_agl = minf(min_agl, x.origin.length() - ground_r)
	max_radius = maxf(max_radius, x.origin.length())
	if _has_prev:
		var rot: float = rad_to_deg(_prev.get_rotation_quaternion().angle_to(b.get_rotation_quaternion()))
		var up_turn: float = rad_to_deg(_prev.y.angle_to(b.y))
		last_rot_deg = rot
		var d: Vector3 = -b.z
		var a0: Vector3 = CamMath.perp(_prev.y, d)
		var roll: float = 0.0
		if a0.length_squared() > 1e-9:
			roll = rad_to_deg(absf(atan2(d.dot(a0.normalized().cross(b.y)), a0.normalized().dot(b.y))))
		max_rot_deg = maxf(max_rot_deg, rot)
		max_up_deg = maxf(max_up_deg, up_turn)
		if up_turn > FLIP_DEG:
			flips += 1
		if rot > FAST_DEG:
			fast_frames += 1
		if dt > 0.0:
			max_roll_dps = maxf(max_roll_dps, roll / dt)
			max_rot_dps = maxf(max_rot_dps, rot / dt)
	_prev = b
	_has_prev = true


## Roll of the camera up against the local vertical, for views that should stay head-up (|d.n| small).
func add_horizon(x: Transform3D) -> void:
	var n: Vector3 = x.origin.normalized()
	var d: Vector3 = -x.basis.z
	var ref: Vector3 = CamMath.perp(n, d)
	if ref.length_squared() < 0.04:
		return
	var r: float = rad_to_deg(absf(atan2(d.dot(ref.normalized().cross(x.basis.y)), ref.normalized().dot(x.basis.y))))
	max_horizon_roll_deg = maxf(max_horizon_roll_deg, r)


func ok() -> bool:
	return frames > 0 and nan_frames == 0 and flips == 0 and fast_frames == 0 and max_ortho_err < 1e-3


func summary(name: String) -> String:
	return "SUX2 %s frames=%d nan=%d flips=%d fast=%d max_up_deg=%.2f max_rot_deg=%.2f max_rot_dps=%.0f max_roll_dps=%.0f min_agl=%.2f max_alt=%.0f ortho=%.6f horizon_roll=%.1f" % [
		name, frames, nan_frames, flips, fast_frames, max_up_deg, max_rot_deg, max_rot_dps, max_roll_dps, min_agl,
		max_radius - Sphere.PLANET_RADIUS, max_ortho_err, max_horizon_roll_deg]


static func _is_nan(v: Vector3) -> bool:
	return is_nan(v.x) or is_nan(v.y) or is_nan(v.z) or is_inf(v.x) or is_inf(v.y) or is_inf(v.z)


static func _ortho_err(b: Basis) -> float:
	var e: float = absf(b.x.length() - 1.0) + absf(b.y.length() - 1.0) + absf(b.z.length() - 1.0)
	e += absf(b.x.dot(b.y)) + absf(b.y.dot(b.z)) + absf(b.x.dot(b.z))
	return e + absf(b.determinant() - 1.0)
