class_name AssistState extends RefCounted
## Small per-pilot memory of the assist stack: timers, captured cruise targets, the MOUSE_AIM vector.
## `mouse_px`, `roll_key`, `yaw_key` are per-tick inputs the caller fills before `AssistStack.apply`.

var mouse_px: Vector2 = Vector2.ZERO   # accumulated mouse motion this tick (pixels), MOUSE_AIM only
var roll_key: float = 0.0              # A / D roll override in MOUSE_AIM: -1 / +1, 0 none
var yaw_key: float = 0.0               # Q / E yaw in MOUSE_AIM: + nose left
var aim: Vector3 = Vector3.ZERO        # MOUSE_AIM world aim direction; ZERO = capture the nose on the next tick
var neutral_s: float = 0.0             # seconds of neutral input (auto-level and cruise engage after the delay)
var fire_s: float = 1.0e9              # seconds since FIRE1 was last held (aim assist window)
var cruise_on: bool = false            # cruise has captured targets and is engaged
var cruise_heading: Vector3 = Vector3.ZERO
var cruise_alt: float = 0.0            # AGL (m) in AGL mode, else the radius from the moon centre
var cruise_use_agl: bool = false
var cruise_speed_hold: float = 0.0     # forward speed captured when cruise engaged (auto-throttle off)


func reset() -> void:
	mouse_px = Vector2.ZERO
	roll_key = 0.0
	yaw_key = 0.0
	aim = Vector3.ZERO
	neutral_s = 0.0
	fire_s = 1.0e9
	cruise_on = false
	cruise_heading = Vector3.ZERO
	cruise_alt = 0.0
	cruise_use_agl = false
	cruise_speed_hold = 0.0
