class_name AssistProfile extends RefCounted
## Which assists run and how hard (06 s2.3, s3.6). `build` applies the tier rule: in ranked the tier is
## `InputClass.ranked_tier(match, active)` and no pref can lift an assist above it; outside ranked the tier is the
## active class default or the `tier` pref. The numbers come from `tuning`, a plain snapshot of `defs/assists.json`
## (content hash, R0 C2-34) made by `app`; `build` applies `default_tuning()`, the 06 s3.6 values, which is the only place
## assist numbers appear as literals (UX-62).

enum Tier { RAW, STANDARD, FULL }        # ordered like InputClass.TIER_*, so min() picks the weaker tier
enum Steer { DIRECT, ARCADE, MOUSE_AIM }


var tier: Tier = Tier.RAW
var steer: Steer = Steer.DIRECT
var auto_level: bool = false
var auto_dock: bool = false
var auto_throttle: bool = false          # FULL default true, STANDARD option (default off)
var cruise: bool = false                 # FULL, default true on touch (08 I-16)
var bomb_release: bool = false           # FULL only (C3-23)
var aim_assist_deg: float = 0.0          # FULL 6, STANDARD 3, RAW 0
var aim_assist_k: float = 0.0            # FULL 0.4, STANDARD 0.25
var invert_pitch: bool = false
var theta_trim_deg: float = 0.0          # auto-level nose trim per ship (default 4 deg)
var level_delay_s: float = 0.0          # neutral time before auto-level / cruise engage
var throttle_gain_mps: float = 0.0      # thrust = clamp((v* - v_fwd) / 15, 0, 1)
var throttle_brake_mps: float = 0.0     # BRAKE when v_fwd - v* > 25
var aim_range_m: float = 0.0           # AimAssist candidate range
var aim_hold_s: float = 0.0              # AimAssist stays on this long after FIRE1 is released
var aim_oppose: float = 0.0              # AimAssist yields to opposing input above this
var cruise_heading_gain: float = 0.0     # bank target per radian of heading error
var cruise_max_bank_deg: float = 0.0
var cruise_alt_gain_deg_per_m: float = 0.0
var cruise_max_climb_deg: float = 0.0
var cruise_yaw_span_deg: float = 0.0
var cruise_yaw_coord: float = 0.0


## A fresh profile holds the 06 s3.6 default numbers (`default_tuning()`), so the values exist once.
func _init() -> void:
	_apply_numbers(self, {})


## The 06 s3.6 values in the shape of `defs/assists.json`: the defaults `build` applies and the fallback of any key a
## `tuning` snapshot lacks. The only assist literals in `input/assists/**`.
static func default_tuning() -> Dictionary:
	return {
		"aim_assist_deg": {"RAW": 0.0, "STANDARD": 3.0, "FULL": 6.0},
		"aim_assist_k": {"RAW": 0.0, "STANDARD": 0.25, "FULL": 0.4},
		"aim_range_m": 800.0, "aim_hold_s": 0.5, "aim_oppose": 0.5, "level_delay_s": 0.25,
		"theta_trim_deg": 4.0, "theta_trim_overrides_deg": {},
		"throttle_gain_mps": 15.0, "throttle_brake_mps": 25.0,
		"cruise": {"heading_gain": 1.0, "max_bank_deg": 30.0, "alt_gain_deg_per_m": 0.1, "max_climb_deg": 15.0,
			"yaw_span_deg": 10.0, "yaw_coord": 0.3},
	}


## `build_tuned` with the 06 s3.6 defaults.
static func build(match_class: int, active_class: int, ranked: bool, prefs: Dictionary) -> AssistProfile:
	return build_tuned(match_class, active_class, ranked, prefs, default_tuning())


## `prefs` is a plain snapshot of the settings (SettingsModel): optional keys `tier` (int, unranked only), `steer`,
## `auto_level`, `auto_dock`, `auto_throttle`, `cruise`, `bomb_release`, `invert_pitch`. A pref can switch an allowed
## assist off, and can opt in only where the tier rule allows it (06 s3.6 Tiers column). `tuning` is a plain snapshot of
## `ContentDB.assists` (`AssistDef.raw`) made by `app`; absent keys fall back to `default_tuning()`.
static func build_tuned(match_class: int, active_class: int, ranked: bool, prefs: Dictionary, tuning: Dictionary) -> AssistProfile:
	var p: AssistProfile = AssistProfile.new()
	var t: int = InputClass.default_tier(active_class)
	if ranked:
		t = InputClass.ranked_tier(match_class, active_class)
	elif prefs.has("tier"):
		t = clampi(_num(prefs, "tier", t), InputClass.TIER_RAW, InputClass.TIER_FULL)
	p.tier = t as Tier
	p.steer = _default_steer(active_class)
	if prefs.has("steer"):
		p.steer = clampi(_num(prefs, "steer", p.steer), Steer.DIRECT, Steer.MOUSE_AIM) as Steer
	var std: bool = t >= InputClass.TIER_STANDARD
	var full: bool = t >= InputClass.TIER_FULL
	p.auto_level = std and _flag(prefs, "auto_level", true)
	p.auto_dock = (std and _flag(prefs, "auto_dock", true)) or (not ranked and _flag(prefs, "auto_dock", false))
	p.auto_throttle = std and _flag(prefs, "auto_throttle", full)
	p.cruise = full and _flag(prefs, "cruise", active_class == InputClass.Kind.TOUCH)
	p.bomb_release = full and _flag(prefs, "bomb_release", true)
	p.invert_pitch = _flag(prefs, "invert_pitch", false)
	_apply_numbers(p, tuning)
	return p


## The auto-level / cruise nose trim for `ship_id`: its entry in `theta_trim_overrides_deg`, else `theta_trim_deg`.
static func theta_trim_for(tuning: Dictionary, ship_id: StringName) -> float:
	var d: Dictionary = default_tuning()
	var ov: Variant = tuning.get("theta_trim_overrides_deg", {})
	if ov is Dictionary:
		var od: Dictionary = ov
		if od.has(String(ship_id)):
			return _val(od, String(ship_id), 0.0)
	return _val(tuning, "theta_trim_deg", _val(d, "theta_trim_deg", 0.0))


static func _apply_numbers(p: AssistProfile, tuning: Dictionary) -> void:
	var d: Dictionary = default_tuning()
	var key: String = Tier.keys()[p.tier]
	p.aim_assist_deg = _tiered(tuning, d, "aim_assist_deg", key)
	p.aim_assist_k = _tiered(tuning, d, "aim_assist_k", key)
	p.aim_range_m = _val(tuning, "aim_range_m", _val(d, "aim_range_m", 0.0))
	p.aim_hold_s = _val(tuning, "aim_hold_s", _val(d, "aim_hold_s", 0.0))
	p.aim_oppose = _val(tuning, "aim_oppose", _val(d, "aim_oppose", 0.0))
	p.level_delay_s = _val(tuning, "level_delay_s", _val(d, "level_delay_s", 0.0))
	p.theta_trim_deg = _val(tuning, "theta_trim_deg", _val(d, "theta_trim_deg", 0.0))
	p.throttle_gain_mps = _val(tuning, "throttle_gain_mps", _val(d, "throttle_gain_mps", 0.0))
	p.throttle_brake_mps = _val(tuning, "throttle_brake_mps", _val(d, "throttle_brake_mps", 0.0))
	var c: Dictionary = _dict(tuning, "cruise")
	var dc: Dictionary = _dict(d, "cruise")
	p.cruise_heading_gain = _val(c, "heading_gain", _val(dc, "heading_gain", 0.0))
	p.cruise_max_bank_deg = _val(c, "max_bank_deg", _val(dc, "max_bank_deg", 0.0))
	p.cruise_alt_gain_deg_per_m = _val(c, "alt_gain_deg_per_m", _val(dc, "alt_gain_deg_per_m", 0.0))
	p.cruise_max_climb_deg = _val(c, "max_climb_deg", _val(dc, "max_climb_deg", 0.0))
	p.cruise_yaw_span_deg = _val(c, "yaw_span_deg", _val(dc, "yaw_span_deg", 0.0))
	p.cruise_yaw_coord = _val(c, "yaw_coord", _val(dc, "yaw_coord", 0.0))


static func _dict(d: Dictionary, key: String) -> Dictionary:
	var v: Variant = d.get(key, {})
	if v is Dictionary:
		var r: Dictionary = v
		return r
	return {}


static func _val(d: Dictionary, key: String, fallback: float) -> float:
	var v: Variant = d.get(key, fallback)
	if v is float or v is int:
		var f: float = v
		return f
	return fallback


static func _tiered(tuning: Dictionary, defaults: Dictionary, key: String, tier_key: String) -> float:
	return _val(_dict(tuning, key), tier_key, _val(_dict(defaults, key), tier_key, 0.0))


static func _flag(prefs: Dictionary, key: String, fallback: bool) -> bool:
	var v: Variant = prefs.get(key, fallback)
	if v is bool:
		var b: bool = v
		return b
	return fallback


static func _num(prefs: Dictionary, key: String, fallback: int) -> int:
	var v: Variant = prefs.get(key, fallback)
	if v is int:
		var i: int = v
		return i
	return fallback


static func _default_steer(active_class: int) -> Steer:
	match active_class:
		InputClass.Kind.TOUCH:
			return Steer.ARCADE
		InputClass.Kind.POINTER:
			return Steer.MOUSE_AIM
	return Steer.DIRECT
