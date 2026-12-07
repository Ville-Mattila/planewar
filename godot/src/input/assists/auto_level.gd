class_name AutoLevel extends RefCounted
## Auto-level (06 s3.6, FULL and STANDARD): wings to level and nose to the trim pitch. Writes roll and pitch only; the
## stack engages it after 0.25 s of neutral input and drops it the instant the pilot moves.

const SPAN_RAD: float = deg_to_rad(30.0)
const SINK_GAIN: float = 0.05          # pitch per m/s of vertical speed
const PITCH_LIMIT: float = 0.6


## `phi` = bank (> 0 right wing down), `theta` = asin(f.n), `v_n` = v.n in m/s, `trim_rad` = nose trim per ship.
static func apply(phi: float, theta: float, v_n: float, trim_rad: float, out: PilotInput) -> void:
	out.roll = clampf(-phi / SPAN_RAD, -1.0, 1.0)
	out.pitch = clampf(-SINK_GAIN * v_n - (theta - trim_rad) / SPAN_RAD, -PITCH_LIMIT, PITCH_LIMIT)
