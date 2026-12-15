class_name AssistStack extends RefCounted
## The assist stack (06 s2.3, s3.6): raw mapper output -> steering (ARCADE, MOUSE_AIM) -> thrust (AutoThrottle, Cruise)
## -> attitude (Cruise, else AutoLevel) -> AimAssist -> BombRelease -> DOCK gate. Runs once per sim tick, mutates and
## returns `raw`. Only AutoThrottle and CruiseAssist write thrust. An invalid `ctx` writes no axis or thrust; the
## button gates still run.

const NEUTRAL_EPS: float = 0.05    # |axis| at or below this counts as neutral (stick or keys at rest)


## `dt` = tick length in seconds (06 names `apply(raw, ctx, profile, state)`; the timers need `dt`).
static func apply(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, state: AssistState, dt: float) -> PilotInput:
	if not ctx.valid:
		gate_buttons(raw, ctx, profile)
		return raw
	var n: Vector3 = ctx.up
	var neutral: bool = _is_neutral(raw, ctx, profile, state)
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
		CruiseAssist.apply_profile(state, ctx, profile, raw)
	elif engaged and profile.auto_level:
		AutoLevel.apply(phi, AssistMath.pitch_angle(ctx.basis, n), ctx.vel.dot(n), trim, raw)
	if engaged and (cruising or profile.auto_level):
		state.aim = Vector3.ZERO   # MOUSE_AIM restarts from the nose when the pilot moves again
	_thrust(raw, ctx, profile, state)
	AimAssist.apply_profile(ctx, profile, state.fire_s, raw)
	gate_buttons(raw, ctx, profile)
	return raw


## The two button gates, which also run without a valid context and in TURRET: DOCK is stripped unless
## `profile.auto_dock` or `ctx.hook_available` (the wreck hook is a pilot press, not an assist; R0 A-176); FIRE2 goes through BombRelease when bomb release is on and the secondary is a bomb, and is
## withheld when the context is invalid (no prediction, unknown secondary: fail closed).
static func gate_buttons(raw: PilotInput, ctx: AssistContext, profile: AssistProfile) -> void:
	if profile.bomb_release and (not ctx.valid or ctx.secondary_is_bomb):
		BombRelease.apply(ctx.valid and ctx.bomb_hit_predicted, raw)
	if not (profile.auto_dock or ctx.hook_available):
		raw.buttons &= ~PilotInput.DOCK


static func _is_neutral(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, st: AssistState) -> bool:
	if profile.steer == AssistProfile.Steer.MOUSE_AIM:
		if st.mouse_px != Vector2.ZERO or st.roll_key != 0.0 or st.yaw_key != 0.0:
			return false
		# a standing aim offset is input: neutral only once the nose is on the aim (06 s3.5 8 deg threshold)
		return st.aim == Vector3.ZERO or acos(clampf((-ctx.basis.z).dot(st.aim), -1.0, 1.0)) <= MouseAim.ROLL_TO_AIM_ALPHA_RAD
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
