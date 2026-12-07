class_name AssistMath extends RefCounted
## Pure attitude helpers for the assist stack (06 s5.2, s3.6). Basis convention: f = -z, u = y, r = x; n = pos.normalized().
## Sign convention of PilotInput: pitch + nose up, yaw + nose left, roll + right wing down (bank > 0 = right wing down).


## Bank angle (06 s5.2): > 0 = right wing down; 0 when the nose points along `n`.
static func bank_angle(b: Basis, n: Vector3) -> float:
	var f: Vector3 = -b.z
	var n_perp: Vector3 = n - f * f.dot(n)
	if n_perp.length_squared() < 1e-6:
		return 0.0
	n_perp = n_perp.normalized()
	return atan2(-b.x.dot(n_perp), b.y.dot(n_perp))


## Nose elevation above the local tangent plane: asin(f.n).
static func pitch_angle(b: Basis, n: Vector3) -> float:
	return asin(clampf((-b.z).dot(n), -1.0, 1.0))


## Unit heading in the tangent plane of `n` (nose projected); ZERO when the nose is along `n`.
static func heading(b: Basis, n: Vector3) -> Vector3:
	var f: Vector3 = -b.z
	var h: Vector3 = f - n * f.dot(n)
	return h.normalized() if h.length_squared() > 1e-6 else Vector3.ZERO


## Signed angle from `from` to `to` about `n` (> 0 = counter-clockwise seen from above = toward the left of the nose).
static func signed_angle(from: Vector3, to: Vector3, n: Vector3) -> float:
	return atan2(from.cross(to).dot(n), from.dot(to))


## Straight-line lead (06 s6.3, no gravity): unit direction from the shooter to the intercept point, the slug
## carrying the shooter's velocity. ZERO when `speed <= 0` or the lead point coincides with the shooter.
static func lead_dir(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float) -> Vector3:
	if speed <= 0.0:
		return Vector3.ZERO
	var t: float = p_t.distance_to(p_s) / speed
	var lp: Vector3 = p_t
	for _i: int in 3:
		lp = p_t + (v_t - v_s) * t
		t = lp.distance_to(p_s) / speed
	var d: Vector3 = lp - p_s
	return d.normalized() if d.length_squared() > 1e-6 else Vector3.ZERO
