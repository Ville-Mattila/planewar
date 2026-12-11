class_name NearFarPolicy extends RefCounted
## UX-14, 06 s5.5: the camera near/far planes. The default policy is 03's formula
## `near = clamp(near_base + near_per_m * h_cam, near_base, near_max)` (R0 C2-28), h_cam = camera height above
## ground, so Chase, turret and ground cams sit at 0.3 m; `ORBIT_ALT` is 06's earlier orbit formula, the named
## alternative S-WORLD-1 (TA-25) may choose. Far is `far_m` always (ADR-02). Replaceable without touching the rig:
## subclass and override `planes`. Reads camera.json `near_far` through CameraTuning; spec defaults are the CamMath consts.

enum Kind { DEFAULT, ORBIT_ALT }

## `tier` argument of `planes` when the caller is blending tiers (transitions): the formulas ignore it.
const TIER_ANY: int = -1

var kind: Kind = Kind.DEFAULT
var near_base: float = CamMath.NEAR_BASE
var near_per_m: float = CamMath.NEAR_PER_M
var near_max: float = CamMath.NEAR_MAX
var far_m: float = CamMath.FAR_PLANE
var alt_near_min: float = CamMath.NEAR_ALT_MIN
var alt_a0: float = CamMath.NEAR_ALT_A0
var alt_span: float = CamMath.NEAR_ALT_SPAN
var alt_rise: float = CamMath.NEAR_ALT_RISE


func _init(tuning: CameraTuning = null) -> void:
	if tuning != null:
		configure(tuning)


## Reads camera.json `near_far` (`policy` "default" or "orbit_alt"); missing keys keep the spec defaults.
func configure(tuning: CameraTuning) -> void:
	var sec: Dictionary = tuning.section("near_far")
	near_base = CameraTuning.as_num(sec, "near_base_m", CamMath.NEAR_BASE)
	near_per_m = CameraTuning.as_num(sec, "near_per_m", CamMath.NEAR_PER_M)
	near_max = CameraTuning.as_num(sec, "near_max_m", CamMath.NEAR_MAX)
	far_m = CameraTuning.as_num(sec, "far_m", CamMath.FAR_PLANE)
	var alt: Dictionary = tuning.section("near_far/orbit_alt")
	alt_near_min = CameraTuning.as_num(alt, "near_min_m", CamMath.NEAR_ALT_MIN)
	alt_a0 = CameraTuning.as_num(alt, "a0_m", CamMath.NEAR_ALT_A0)
	alt_span = CameraTuning.as_num(alt, "span_m", CamMath.NEAR_ALT_SPAN)
	alt_rise = CameraTuning.as_num(alt, "rise_m", CamMath.NEAR_ALT_RISE)
	kind = Kind.ORBIT_ALT if str(sec.get("policy", "default")) == "orbit_alt" else Kind.DEFAULT


## (near, far) for a camera `agl` metres above the ground in `tier` (CameraRig.Tier ordinal or TIER_ANY).
func planes(_tier: int, agl: float) -> Vector2:
	return Vector2(near(agl), far_m)


func near(agl: float) -> float:
	if kind == Kind.ORBIT_ALT:
		return clampf(alt_near_min + (agl - alt_a0) * alt_rise / alt_span, alt_near_min, near_max)
	return clampf(near_base + near_per_m * agl, near_base, near_max)
