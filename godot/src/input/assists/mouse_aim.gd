class_name MouseAim extends RefCounted
## MOUSE_AIM steering (06 s3.5, pointer default): the mouse rotates a world aim vector `a`; the ship chases it.
## A pure mapping, not an assist (P-4). `rotate_aim` is the instructor, `steer` writes pitch, yaw, roll.
## Yaw is signed for PilotInput (+ nose left): the 06 formula gives the nose-right sign, flipped here.

const DEG_PER_PX: float = 0.12
const PITCH_LIMIT_RAD: float = deg_to_rad(85.0)
const PITCH_SPAN_RAD: float = deg_to_rad(15.0)
const YAW_SPAN_RAD: float = deg_to_rad(10.0)
const ROLL_SPAN_RAD: float = deg_to_rad(40.0)
const ROLL_TO_AIM_ALPHA_RAD: float = deg_to_rad(8.0)


## New aim direction after `mouse_px` of motion: yaw about `n` (mouse right = aim right), pitch about the
## tangent right (mouse up = aim up), 0.12 deg per px, elevation above the tangent plane clamped to +-85 deg.
static func rotate_aim(a: Vector3, n: Vector3, mouse_px: Vector2, invert_pitch: bool) -> Vector3:
	var d: Vector3 = a.normalized()
	var k: float = deg_to_rad(DEG_PER_PX)
	d = d.rotated(n, -mouse_px.x * k)
	var right: Vector3 = d.cross(n)
	if right.length_squared() < 1e-6:
		return d
	right = right.normalized()
	var up_px: float = mouse_px.y if invert_pitch else -mouse_px.y
	var el: float = asin(clampf(d.dot(n), -1.0, 1.0))
	var el_new: float = clampf(el + up_px * k, -PITCH_LIMIT_RAD, PITCH_LIMIT_RAD)
	d = d.rotated(right, el_new - el)
	return d


## Steering toward `a` in body components; `roll_key` (A / D: -1 / +1) replaces the roll, `yaw_key` (+ nose left) adds yaw.
static func steer(a: Vector3, b: Basis, phi: float, roll_key: float, yaw_key: float, out: PilotInput) -> void:
	var ax: float = a.dot(b.x)
	var ay: float = a.dot(b.y)
	var az: float = a.dot(-b.z)
	var alpha: float = acos(clampf(az, -1.0, 1.0))
	out.pitch = clampf(atan2(ay, az) / PITCH_SPAN_RAD, -1.0, 1.0)
	out.yaw = clampf(-atan2(ax, az) / YAW_SPAN_RAD + yaw_key, -1.0, 1.0)
	if roll_key != 0.0:
		out.roll = signf(roll_key)
	elif alpha > ROLL_TO_AIM_ALPHA_RAD and ay > 0.0:
		out.roll = clampf(atan2(ax, ay) / ROLL_SPAN_RAD, -1.0, 1.0)
	else:
		out.roll = clampf(-phi / ROLL_SPAN_RAD, -1.0, 1.0)
