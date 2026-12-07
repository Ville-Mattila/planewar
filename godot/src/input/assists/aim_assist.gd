class_name AimAssist extends RefCounted
## Aim assist (06 s3.6, FULL 6 deg k 0.4, STANDARD 3 deg k 0.25). Candidates are hostiles <= 800 m; each gets the
## 06 s6.3 straight-line lead point; the smallest angular error `e` inside the cone wins. While FIRE1 is held and for
## 0.5 s after, adds `k * e_pitch / cone` and `k * e_yaw / cone` to the axes, except against opposing input > 0.5.
## Never touches thrust or buttons. Errors are in PilotInput signs (pitch + nose up, yaw + nose left).

const RANGE_M: float = 800.0
const HOLD_S: float = 0.5
const OPPOSE: float = 0.5


## Best candidate as Vector3(e_pitch, e_yaw, e) in radians; z < 0 means none inside the cone.
static func pick(ctx: AssistContext, cone_rad: float) -> Vector3:
	var best: Vector3 = Vector3(0.0, 0.0, -1.0)
	if cone_rad <= 0.0 or ctx.muzzle_speed <= 0.0:
		return best
	var b: Basis = ctx.basis
	var f: Vector3 = -b.z
	var n_t: int = mini(ctx.targets_pos.size(), ctx.targets_vel.size())
	for i: int in n_t:
		var tp: Vector3 = ctx.targets_pos[i]
		if tp.distance_squared_to(ctx.pos) > RANGE_M * RANGE_M:
			continue
		var d: Vector3 = AssistMath.lead_dir(ctx.pos, ctx.vel, tp, ctx.targets_vel[i], ctx.muzzle_speed)
		if d == Vector3.ZERO:
			continue
		var e: float = acos(clampf(f.dot(d), -1.0, 1.0))
		if e > cone_rad or (best.z >= 0.0 and e >= best.z):
			continue
		var df: float = d.dot(f)
		best = Vector3(atan2(d.dot(b.y), df), -atan2(d.dot(b.x), df), e)
	return best


## Adds the correction to `out.pitch` / `out.yaw`. `fire_s` = seconds since FIRE1 was last held (0 while held).
static func apply(ctx: AssistContext, deg: float, k: float, fire_s: float, out: PilotInput) -> void:
	if deg <= 0.0 or fire_s > HOLD_S:
		return
	var cone: float = deg_to_rad(deg)
	var pick_v: Vector3 = pick(ctx, cone)
	if pick_v.z < 0.0:
		return
	var dp: float = k * pick_v.x / cone
	var dy: float = k * pick_v.y / cone
	if not (dp * out.pitch < 0.0 and absf(out.pitch) > OPPOSE):
		out.pitch = clampf(out.pitch + dp, -1.0, 1.0)
	if not (dy * out.yaw < 0.0 and absf(out.yaw) > OPPOSE):
		out.yaw = clampf(out.yaw + dy, -1.0, 1.0)
