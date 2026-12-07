class_name AssistProfile extends RefCounted
## Which assists run and how hard (06 s2.3, s3.6). `build` applies the tier rule: in ranked the tier is
## `InputClass.ranked_tier(match, active)` and no pref can lift an assist above it; outside ranked the tier is the
## active class default or the `tier` pref. The numbers below are the 06 s3.6 values; UX-08 moves the fairness-relevant
## ones into `defs/assists.json` (content hash) and `build` then reads them from there.

enum Tier { RAW, STANDARD, FULL }        # ordered like InputClass.TIER_*, so min() picks the weaker tier
enum Steer { DIRECT, ARCADE, MOUSE_AIM }

const _AIM_DEG_FULL: float = 6.0
const _AIM_DEG_STANDARD: float = 3.0
const _AIM_K_FULL: float = 0.4
const _AIM_K_STANDARD: float = 0.25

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
var theta_trim_deg: float = 4.0          # auto-level nose trim per ship (default 4 deg)
var level_delay_s: float = 0.25          # neutral time before auto-level / cruise engage
var throttle_gain_mps: float = 15.0      # thrust = clamp((v* - v_fwd) / 15, 0, 1)
var throttle_brake_mps: float = 25.0     # BRAKE when v_fwd - v* > 25


## `prefs` is a plain snapshot of the settings (SettingsModel): optional keys `tier` (int, unranked only), `steer`,
## `auto_level`, `auto_dock`, `auto_throttle`, `cruise`, `bomb_release`, `invert_pitch`. A pref can switch an allowed
## assist off, and can opt in only where the tier rule allows it (06 s3.6 Tiers column).
static func build(match_class: int, active_class: int, ranked: bool, prefs: Dictionary) -> AssistProfile:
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
	p.aim_assist_deg = _AIM_DEG_FULL if full else (_AIM_DEG_STANDARD if std else 0.0)
	p.aim_assist_k = _AIM_K_FULL if full else (_AIM_K_STANDARD if std else 0.0)
	p.invert_pitch = _flag(prefs, "invert_pitch", false)
	return p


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
