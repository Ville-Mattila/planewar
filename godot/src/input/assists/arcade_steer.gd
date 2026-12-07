class_name ArcadeSteer extends RefCounted
## ARCADE steering (06 s3.5, touch default): the stick sets a target bank, pitch pulls into the turn, yaw coordinates.
## A pure mapping, not an assist (P-4): it reads only the ship's own bank. Writes roll, pitch, yaw; never thrust or buttons.
## Yaw is signed for PilotInput (+ nose left), so a right turn (x' > 0) gives a negative yaw.

const MAX_BANK_RAD: float = deg_to_rad(70.0)
const ROLL_SPAN_RAD: float = deg_to_rad(35.0)
const PULL_GAIN: float = 0.6
const PULL_BANK_RAD: float = deg_to_rad(45.0)
const YAW_GAIN: float = 0.3


## `stick` = response-curved stick (x' right +, y' up +); `phi` = bank angle (> 0 = right wing down).
static func apply(stick: Vector2, phi: float, out: PilotInput) -> void:
	var phi_target: float = stick.x * MAX_BANK_RAD
	out.roll = clampf((phi_target - phi) / ROLL_SPAN_RAD, -1.0, 1.0)
	out.pitch = clampf(stick.y + PULL_GAIN * absf(stick.x) * clampf(absf(phi) / PULL_BANK_RAD, 0.0, 1.0), -1.0, 1.0)
	out.yaw = -YAW_GAIN * stick.x
