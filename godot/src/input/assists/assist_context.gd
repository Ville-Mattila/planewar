class_name AssistContext extends RefCounted
## World knowledge for the assist stack (06 s2.3), filled by `app` from SimView each tick; `input` never reads SimView.
## `valid` false (no predicted pose yet) makes the stack pass the raw input through unchanged.

var valid: bool = false
var pos: Vector3 = Vector3.ZERO
var vel: Vector3 = Vector3.ZERO
var basis: Basis = Basis.IDENTITY          # predicted render state of the possessed entity
var up: Vector3 = Vector3.UP               # normalize(pos)
var agl: float = 0.0
var max_rates: Vector3 = Vector3.ZERO      # pitch, yaw, roll in rad/s from the def
var cruise_speed: float = 0.0
var muzzle_speed: float = 0.0
var targets_pos: PackedVector3Array = PackedVector3Array()   # hostiles in team vision <= 1,000 m
var targets_vel: PackedVector3Array = PackedVector3Array()
var pad_pos: Vector3 = Vector3.ZERO
var pad_dist: float = 0.0
var pad_free: bool = false
var bomb_hit_predicted: bool = false       # predicted bomb impact within 15 m of an enemy footprint or ground unit (s6.3)
var secondary_is_bomb: bool = false         # the possessed ship's FIRE2 weapon is a bomb (not a rocket); `app` fills it from the def (R0 ruling PR #249)
var hook_available: bool = false           # the possessed ship has a free tow slot and a free wreck within salvage_hook_m; `app` fills it (R0 A-108, A-176): keeps the DOCK bit without auto_dock
