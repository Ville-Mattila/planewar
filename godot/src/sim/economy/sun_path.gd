class_name SunPath extends RefCounted
## Sun direction for the power model (02 s8.4, O-4). A period of 0 is the matchmade fixed sun along +Z; a positive
## `sun_period_s` (campaign / custom moving sun, MatchRules) turns the sun about the X axis once per period, starting at
## +Z advanced by `sun_phase_deg` (GD-33, 02 s16.3 `sun_axis` "x"). GD-33 also owns the terminator crossing of a place
## and the `cold_trap_sunlit_mult` rule. Pure statics: no state, no RNG.


## Unit sun direction `t_s` seconds into the match; `phase_deg` is the sun's angle at t = 0 (0 = +Z, 90 = +Y).
static func dir_at(period_s: float, t_s: float, phase_deg: float = 0.0) -> Vector3:
	if period_s <= 0.0:
		return Vector3.BACK
	var a: float = TAU * fposmod(t_s, period_s) / period_s + deg_to_rad(phase_deg)
	return Vector3(0.0, sin(a), cos(a))


## Seconds into the period (0 <= t < period) at which the terminator crosses `up` (a unit up vector): the sun sets there
## when `setting` (elevation falls through 0, dusk), rises otherwise (dawn). INF for a fixed sun or a place on the X axis
## (the poles of the sun's turn), where the sun never crosses the horizon.
static func crossing_s(period_s: float, phase_deg: float, up: Vector3, setting: bool = true) -> float:
	if period_s <= 0.0 or Vector2(up.y, up.z).is_zero_approx():
		return INF
	var psi: float = atan2(up.z, up.y)                 # elevation = |(y, z)| * sin(a + psi)
	var a: float = (PI if setting else 0.0) - psi - deg_to_rad(phase_deg)
	return fposmod(a / TAU, 1.0) * period_s


## 02 s8.3 `cold_trap_sunlit_mult`: `mult` while the moving sun is above the horizon of the Cold Trap at `up`, else 1.
## A fixed sun (`period_s` <= 0) never changes the Ice rate.
static func sunlit_mult(period_s: float, t_s: float, phase_deg: float, up: Vector3, mult: float) -> float:
	if period_s <= 0.0:
		return 1.0
	return mult if up.dot(dir_at(period_s, t_s, phase_deg)) > 0.0 else 1.0


## True when `up` lies within `radius_m` (arc length on the datum sphere) of any plateau centre (unit vectors).
static func on_plateau(up: Vector3, centres: PackedVector3Array, radius_m: float) -> bool:
	var min_cos: float = cos(radius_m / Sphere.PLANET_RADIUS)
	for c: Vector3 in centres:
		if up.dot(c) >= min_cos:
			return true
	return false


## Unit centres of the `plateau` named_features of `<map_dir>/features.json` (02 s8.4, GD-23); empty when unreadable.
static func load_plateaus(map_dir: String) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	var f: FileAccess = FileAccess.open(map_dir + "/features.json", FileAccess.READ)
	if f == null:
		return out
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return out
	var d: Dictionary = parsed
	var named: Variant = d.get("named_features", [])
	if not (named is Array):
		return out
	var list: Array = named
	for item: Variant in list:
		if item is Dictionary:
			var e: Dictionary = item
			var dir: Variant = e.get("dir", null)
			if e.get("type", "") == "plateau" and dir is Array:
				var a: Array = dir
				if a.size() == 3:
					var _err: bool = out.append(Vector3(Def.num(a[0]), Def.num(a[1]), Def.num(a[2])).normalized())
	return out

