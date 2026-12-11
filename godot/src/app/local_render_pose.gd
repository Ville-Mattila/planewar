class_name LocalRenderPose extends RefCounted
## Two-tick interpolation of the possessed entity's pose for the camera (UX-39, R0 C1-07) until `Prediction.render_state`
## exists (NET-18): `push` once per sim tick, `sample(alpha)` any number of times per frame, alpha = the fraction of the
## tick elapsed since the last push (0 = previous tick, 1 = latest). A fresh pose (first push, or `reset`) holds still,
## so a possession never sweeps the camera across the moon from the previous entity.

var has_pose: bool = false

var _p0: Vector3 = Vector3.ZERO
var _p1: Vector3 = Vector3.ZERO
var _q0: Quaternion = Quaternion.IDENTITY
var _q1: Quaternion = Quaternion.IDENTITY


func reset() -> void:
	has_pose = false


## The state of the tick that just ran.
func push(pos: Vector3, basis: Basis) -> void:
	var q: Quaternion = basis.get_rotation_quaternion()
	if not has_pose:
		_p0 = pos
		_q0 = q
		has_pose = true
	else:
		_p0 = _p1
		_q0 = _q1
	_p1 = pos
	_q1 = q


func sample(alpha: float) -> Transform3D:
	var a: float = clampf(alpha, 0.0, 1.0)
	return Transform3D(Basis(_q0.slerp(_q1, a)), _p0.lerp(_p1, a))
