class_name AutoThrottle extends RefCounted
## Auto-throttle (06 s3.6, FULL default on, STANDARD option): the slider sets a target speed `v* = h * cruise`,
## thrust closes the gap, BRAKE bleeds an overspeed; a held BRAKE button overrides. One of the two assists that
## write thrust (the other is `CruiseAssist`, which calls `track`).


## Slider-driven: `h` in 0..1 of `cruise_speed`. `v_fwd` = v.f.
static func apply(h: float, v_fwd: float, cruise_speed: float, gain_mps: float, brake_mps: float, out: PilotInput) -> void:
	track(clampf(h, 0.0, 1.0) * cruise_speed, v_fwd, gain_mps, brake_mps, out)


## Holds forward speed `v_star`: thrust = clamp((v* - v_fwd) / gain, 0, 1); BRAKE when v_fwd - v* > brake_mps.
## A BRAKE bit already in `out.buttons` (button held) stays and zeroes the thrust.
static func track(v_star: float, v_fwd: float, gain_mps: float, brake_mps: float, out: PilotInput) -> void:
	out.thrust = clampf((v_star - v_fwd) / gain_mps, 0.0, 1.0)
	if (out.buttons & PilotInput.BRAKE) != 0:
		out.thrust = 0.0
	elif v_fwd - v_star > brake_mps:
		out.buttons |= PilotInput.BRAKE
