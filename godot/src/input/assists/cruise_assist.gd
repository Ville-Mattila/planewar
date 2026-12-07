class_name CruiseAssist extends RefCounted
## Cruise (06 s3.6, 08 I-16; FULL, default on for touch): after the neutral delay it captures heading, speed and
## altitude and holds them (altitude as AGL below 300 m AGL, else the radius from the moon centre); any stick
## input drops it and releasing recaptures. Writes roll, pitch, yaw and, through AutoThrottle, thrust and BRAKE.

const AGL_MODE_M: float = 300.0
const HEADING_GAIN: float = 1.0        # bank target per radian of heading error
const MAX_BANK_RAD: float = deg_to_rad(30.0)
const ROLL_SPAN_RAD: float = deg_to_rad(35.0)
const ALT_GAIN_RAD_PER_M: float = deg_to_rad(0.1)
const MAX_CLIMB_RAD: float = deg_to_rad(15.0)
const YAW_SPAN_RAD: float = deg_to_rad(10.0)
const YAW_COORD: float = 0.3


## Captures the current heading, altitude and forward speed into `st` and marks cruise engaged.
static func capture(st: AssistState, ctx: AssistContext) -> void:
	st.cruise_heading = AssistMath.heading(ctx.basis, ctx.up)
	st.cruise_use_agl = ctx.agl < AGL_MODE_M
	st.cruise_alt = ctx.agl if st.cruise_use_agl else ctx.pos.length()
	st.cruise_speed_hold = ctx.vel.dot(-ctx.basis.z)
	st.cruise_on = true


## Holds the captured heading and altitude: writes roll, pitch, yaw (thrust is the caller's, via `speed_target`).
static func apply(st: AssistState, ctx: AssistContext, trim_rad: float, out: PilotInput) -> void:
	var b: Basis = ctx.basis
	var n: Vector3 = ctx.up
	var phi: float = AssistMath.bank_angle(b, n)
	var h: Vector3 = AssistMath.heading(b, n)
	var e_h: float = 0.0
	if h != Vector3.ZERO and st.cruise_heading != Vector3.ZERO:
		e_h = AssistMath.signed_angle(h, st.cruise_heading, n)   # > 0: target is to the left
	var phi_target: float = clampf(-HEADING_GAIN * e_h, -MAX_BANK_RAD, MAX_BANK_RAD)
	out.roll = clampf((phi_target - phi) / ROLL_SPAN_RAD, -1.0, 1.0)
	out.yaw = YAW_COORD * clampf(e_h / YAW_SPAN_RAD, -1.0, 1.0)
	var alt: float = ctx.agl if st.cruise_use_agl else ctx.pos.length()
	var climb: float = clampf((st.cruise_alt - alt) * ALT_GAIN_RAD_PER_M, -MAX_CLIMB_RAD, MAX_CLIMB_RAD)
	var theta: float = AssistMath.pitch_angle(b, n)
	out.pitch = clampf(-AutoLevel.SINK_GAIN * ctx.vel.dot(n) - (theta - trim_rad - climb) / AutoLevel.SPAN_RAD,
		-AutoLevel.PITCH_LIMIT, AutoLevel.PITCH_LIMIT)
