class_name AssistStack extends RefCounted
## The assist stack (06 s2.3, s3.6): raw mapper output -> steering (ARCADE, MOUSE_AIM) -> thrust (AutoThrottle, Cruise)
## -> attitude (Cruise, else AutoLevel) -> AimAssist -> BombRelease -> DOCK gate. Runs once per sim tick, mutates and
## returns `raw`. Only AutoThrottle and CruiseAssist write thrust. An invalid `ctx` passes the input through unchanged.

const NEUTRAL_EPS: float = 0.05    # |axis| at or below this counts as neutral (stick or keys at rest)


## `dt` = tick length in seconds (06 names `apply(raw, ctx, profile, state)`; the timers need `dt`).
static func apply(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, state: AssistState, dt: float) -> PilotInput:
	if not ctx.valid:
		return raw
	var n: Vector3 = ctx.up
	var neutral: bool = _is_neutral(raw, profile, state)
	state.neutral_s = state.neutral_s + dt if neutral else 0.0
	state.fire_s = 0.0 if (raw.buttons & PilotInput.FIRE1) != 0 else state.fire_s + dt
	var phi: float = AssistMath.bank_angle(ctx.basis, n)
	_steer(raw, ctx, profile, state, phi)
	var engaged: bool = state.neutral_s >= profile.level_delay_s
	var cruising: bool = profile.cruise and engaged
	if cruising and not state.cruise_on:
		CruiseAssist.capture(state, ctx)
	elif not cruising:
		state.cruise_on = false
	var trim: float = deg_to_rad(profile.theta_trim_deg)
	if cruising:
		CruiseAssist.apply(state, ctx, trim, raw)
	elif engaged and profile.auto_level:
		AutoLevel.apply(phi, AssistMath.pitch_angle(ctx.basis, n), ctx.vel.dot(n), trim, raw)
	if engaged and (cruising or profile.auto_level):
		state.aim = Vector3.ZERO   # MOUSE_AIM restarts from the nose when the pilot moves again
	_thrust(raw, ctx, profile, state)
	AimAssist.apply(ctx, profile.aim_assist_deg, profile.aim_assist_k, state.fire_s, raw)
	if profile.bomb_release:
		BombRelease.apply(ctx.bomb_hit_predicted, raw)
	if not profile.auto_dock:
		raw.buttons &= ~PilotInput.DOCK
	return raw


static func _is_neutral(raw: PilotInput, profile: AssistProfile, st: AssistState) -> bool:
	if profile.steer == AssistProfile.Steer.MOUSE_AIM:
		return st.mouse_px == Vector2.ZERO and st.roll_key == 0.0 and st.yaw_key == 0.0
	return absf(raw.pitch) <= NEUTRAL_EPS and absf(raw.roll) <= NEUTRAL_EPS and absf(raw.yaw) <= NEUTRAL_EPS


static func _steer(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, st: AssistState, phi: float) -> void:
	match profile.steer:
		AssistProfile.Steer.ARCADE:
			ArcadeSteer.apply(Vector2(raw.roll, raw.pitch), phi, raw)
		AssistProfile.Steer.MOUSE_AIM:
			var f: Vector3 = -ctx.basis.z
			if st.aim == Vector3.ZERO:
				st.aim = f
			st.aim = MouseAim.rotate_aim(st.aim, ctx.up, st.mouse_px, profile.invert_pitch)
			MouseAim.steer(st.aim, ctx.basis, phi, st.roll_key, st.yaw_key, raw)


static func _thrust(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, st: AssistState) -> void:
	if ctx.cruise_speed <= 0.0 or not (profile.auto_throttle or st.cruise_on):
		return
	var v_fwd: float = ctx.vel.dot(-ctx.basis.z)
	if profile.auto_throttle:
		AutoThrottle.apply(raw.thrust, v_fwd, ctx.cruise_speed, profile.throttle_gain_mps, profile.throttle_brake_mps, raw)
	else:
		AutoThrottle.track(st.cruise_speed_hold, v_fwd, profile.throttle_gain_mps, profile.throttle_brake_mps, raw)
