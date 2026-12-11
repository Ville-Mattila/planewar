class_name CruiseAssist extends RefCounted
## Cruise (06 s3.6, 08 I-16; FULL, default on for touch): after the neutral delay it captures heading, speed and
## altitude and holds them (altitude as AGL below 300 m AGL, else the radius from the moon centre); any stick
## input drops it and releasing recaptures. Writes roll, pitch, yaw and, through AutoThrottle, thrust and BRAKE.

const AGL_MODE_M: float = 300.0
const ROLL_SPAN_RAD: float = deg_to_rad(35.0)


## Captures the current heading, altitude and forward speed into `st` and marks cruise engaged.
static func capture(st: AssistState, ctx: AssistContext) -> void:
	st.cruise_heading = AssistMath.heading(ctx.basis, ctx.up)
	st.cruise_use_agl = ctx.agl < AGL_MODE_M
	st.cruise_alt = ctx.agl if st.cruise_use_agl else ctx.pos.length()
	st.cruise_speed_hold = ctx.vel.dot(-ctx.basis.z)
	st.cruise_on = true


## Holds the captured heading and altitude: writes roll, pitch, yaw (thrust is the caller's, via `speed_target`).
static func apply(st: AssistState, ctx: AssistContext, trim_rad: float, out: PilotInput) -> void:
	var p: AssistProfile = AssistProfile.new()
	p.theta_trim_deg = rad_to_deg(trim_rad)
	apply_profile(st, ctx, p, out)


## `apply` with gains and nose trim from the profile (UX-62).
static func apply_profile(st: AssistState, ctx: AssistContext, profile: AssistProfile, out: PilotInput) -> void:
	var trim_rad: float = deg_to_rad(profile.theta_trim_deg)
	var max_bank: float = deg_to_rad(profile.cruise_max_bank_deg)
	var max_climb: float = deg_to_rad(profile.cruise_max_climb_deg)
	var b: Basis = ctx.basis
	var n: Vector3 = ctx.up
	var phi: float = AssistMath.bank_angle(b, n)
	var h: Vector3 = AssistMath.heading(b, n)
	var e_h: float = 0.0
	if h != Vector3.ZERO and st.cruise_heading != Vector3.ZERO:
		e_h = AssistMath.signed_angle(h, st.cruise_heading, n)   # > 0: target is to the left
	var phi_target: float = clampf(-profile.cruise_heading_gain * e_h, -max_bank, max_bank)
	out.roll = clampf((phi_target - phi) / ROLL_SPAN_RAD, -1.0, 1.0)
	out.yaw = profile.cruise_yaw_coord * clampf(e_h / deg_to_rad(profile.cruise_yaw_span_deg), -1.0, 1.0)
	var alt: float = ctx.agl if st.cruise_use_agl else ctx.pos.length()
	var climb: float = clampf((st.cruise_alt - alt) * deg_to_rad(profile.cruise_alt_gain_deg_per_m), -max_climb, max_climb)
	var theta: float = AssistMath.pitch_angle(b, n)
	out.pitch = clampf(-AutoLevel.SINK_GAIN * ctx.vel.dot(n) - (theta - trim_rad - climb) / AutoLevel.SPAN_RAD,
		-AutoLevel.PITCH_LIMIT, AutoLevel.PITCH_LIMIT)
