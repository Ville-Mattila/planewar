class_name Assist extends RefCounted
## Assist substitution of tick-order step 4 (R0 B.5, C2-04; 05 s1.2, s2.4): pure functions that write the input of
## a possessed entity in place of its pilot's. `SimWorld` calls them on the server (`AssistStep`); `net`'s
## `Prediction` calls them with the same arguments for the client's own ship (ADR-07), so they read nothing but their
## arguments (S8) and a change here is reviewed for both the `sim_ai` and the `net` lane.
##
## LINK_BRIDGE (05 C10, C13; R0 C2-08) is the SAFETY behaviour of 05 s2.4 while the entity stays POSSESSED: pull up
## when the time to impact is below `safety_pull_up_tti_s`, else hold the current velocity, shaped by the 05 s5.3
## terrain lift (drop-free, R0 B.12 A-69). Stateless, so the hold cannot integrate its angle of attack: `trim_lead`
## feeds the steady one forward from the lift law instead (otherwise the path sags under gravity). No pull-up
## hysteresis: the probe runs every tick. The SAFETY overlay of `sim_ai` uses `pull_up`, the threshold, the lift and
## `trim_lead` (as its integrator seed), with its own hysteresis (AiState).


## One tick of LINK_BRIDGE for a ship: one `TerrainProbe.probe` pass (6 samples) into the caller's `probe` scratch,
## then `pull_up` or `hold_velocity` into `out`. `b` is the entity basis as SimView returns it (x right, y up,
## z = -forward); `p`, `v` the sim position and world velocity. Every button is cleared (BRAKE as the law sets it).
static func link_bridge(b: Basis, p: Vector3, v: Vector3, terrain: Terrain, bp: BridgeParams, probe: ProbeResult,
		out: PilotInput) -> void:
	var u: float = v.length()
	var h_req: float = bp.probe.required_clearance(u)
	TerrainProbe.probe(terrain, p, v, bp.probe, h_req, probe)
	var up: Vector3 = p.normalized()
	out.buttons = 0
	if probe.tti_s < bp.pull_up_tti_s:
		pull_up(b, v, up, bp.gains, out)
	else:
		var lift: float = TerrainProbe.drop_free_lift(probe, bp.probe, h_req, u)
		hold_velocity(b, v, lift, up, bp.gains, trim_lead(v, up, bp), out)


## LINK_BRIDGE for a ground unit: stop (thrust 0 is the zero speed fraction). No BRAKE, which held for 0.5 s at
## standstill would reverse the unit (05 s1.1).
static func link_bridge_ground(out: PilotInput) -> void:
	out.thrust = 0.0
	out.pitch = 0.0
	out.yaw = 0.0
	out.roll = 0.0
	out.buttons = 0


## 05 s5.3 PULL_UP through `FlightController.pull_up` (AI-38: nose to the best-climb elevation of the lift law in
## the velocity's vertical plane at the ship's own rates, wings level, thrust 1 above the horizon), every button off.
static func pull_up(b: Basis, v: Vector3, up_local: Vector3, g: FlightGains, out: PilotInput) -> void:
	out.buttons = 0
	FlightController.pull_up(b, v, up_local, g, out)


## Hold velocity `v` as it is now (no snap to a new heading): `track_velocity` toward `v` with the radial speed
## raised by `lift_mps` (v_cmd.radial = v_r + lift, A-69) and the pitch integrator set to `lead` (rad of nose lead,
## `trim_lead`), the throttle integrator zero.
static func hold_velocity(b: Basis, v: Vector3, lift_mps: float, up_local: Vector3, g: FlightGains, lead: float,
		out: PilotInput) -> void:
	var _i: Vector2 = FlightController.track_velocity(b, v, v + up_local * lift_mps, up_local, g, Vector2(lead, 0.0),
		out)


## Steady nose lead (rad) that holds the path of velocity `v` against gravity under the ship's lift law (03 s5.3:
## body-up damping `Kinematics.k_up_effective` turns the body-up velocity into lift): sin(lead) = g_perp / (u k),
## g_perp = gravity across the path. Capped at the FlightGains pitch-integrator clamp; 0 below 1 m/s.
static func trim_lead(v: Vector3, up_local: Vector3, bp: BridgeParams) -> float:
	var u: float = v.length()
	if u < 1.0:
		return 0.0
	var s: float = (v / u).dot(up_local)
	var g_perp: float = bp.probe.gravity * sqrt(maxf(1.0 - s * s, 0.0))
	var k: float = Kinematics.k_up_effective(u, bp.ship, bp.rules)
	if k <= 0.0:
		return bp.gains.integ_max
	return minf(asin(minf(g_perp / (u * k), 1.0)), bp.gains.integ_max)


## Auto-dock (05 s5.5 "Auto-dock assist", AI-10). `inp` is the possessed ship's input of this tick (the human's); returns
## true and overwrites its thrust / pitch / yaw / roll / BRAKE with the L4-L6 landing law (LandingController.step_assist)
## when the assist acts, false and `inp` untouched when the stick stays with the pilot. `st` is the caller's per-ship
## LandingState and the only thing besides `inp` written. At possession the caller passes the AUTOPILOT's state (copied
## from AiState) when the ship was landing: a ship possessed in L5 or L6 then continues in that phase and its
## integrators (05:237, SC-16), instead of dropping back to L4 and climbing to the hover floor. Without a landing in
## progress (any phase before L4, incl. a fresh state) the assist cold-starts in L4 TRANSITION. Rules:
##  - DOCK not held: the stick goes straight back (`st.release()`).
##  - Engage: DOCK held, the pad valid and free (`pad.valid`, not `pad.busy`), the ship above the pad plane and its
##    HORIZONTAL distance in the pad frame <= `radius_m` (flight_common.auto_dock_radius_m, R0 B.12 A-33; altitude is
##    the landing law's business).
##  - Latch (A-34): once in L4-L6 it holds out to `radius_m * latch_mult` (flight_common.auto_dock_latch_mult).
##  - The pad lost or taken while engaged hands the stick back and sets `st.assist_off` until DOCK is released.
##    Unlike the autopilot it never aborts for horizontal error, sink or TTI: the law (height floor, climb-back off the
##    pad) keeps flying, a human has no go-around.
##  - `st.assist_near` is set on every acting tick within `radius_m` of the pad: a landing with it set is AUTO, without
##    it manual ("no assist tick in the final 150 m"). The sim reads it at the LANDING event and then calls `st.reset()`.
## BOOST and FLIP are cleared while the assist acts, other buttons are kept.
static func auto_dock(st: LandingState, ship: ShipSnapshot, pad: PadSnapshot, prm: LandingParams, g: FlightGains,
		radius_m: float, latch_mult: float, inp: PilotInput) -> bool:
	if (inp.buttons & PilotInput.DOCK) == 0:
		st.release()
		return false
	if st.assist_off or st.phase == LandingController.Phase.DONE:
		return false
	var engaged: bool = st.phase >= LandingController.Phase.TRANSITION
	if not engaged and (not pad.valid or pad.busy):
		return false
	var rel: Vector3 = ship.p - pad.p
	var hc: float = rel.dot(pad.n)
	var ed: float = (rel - pad.n * hc).length()
	if engaged:
		if ed > radius_m * latch_mult:
			st.release()
			return false
		if not pad.valid or pad.busy:
			st.assist_off = true
			st.abort_reason = LandingController.Abort.PAD_INVALID if not pad.valid else LandingController.Abort.PAD_BUSY
			return false
	elif ed > radius_m or hc <= 0.0:
		return false
	else:
		st.phase = LandingController.Phase.TRANSITION
		st.integ = Vector2.ZERO
	var _ph: int = LandingController.step_assist(st, ship, pad, prm, g, inp)
	inp.buttons &= ~(PilotInput.BOOST | PilotInput.FLIP)
	if ed <= radius_m:
		st.assist_near = true
	return true


## R0 B.34 A-165, the W12 pick rule: the id in `ids` whose `pos` is nearest `ship_pos` by centre distance, <= `reach_m`
## (`<=` hooks), the lowest slot on a tie; 0 when none. Pure: `Salvage.claim_docks` (server) and NET-18's prediction call it.
static func dock_pick(ship_pos: Vector3, ids: PackedInt64Array, pos: PackedVector3Array, reach_m: float) -> int:
	var best: int = 0
	var best_d: float = reach_m * reach_m
	for i: int in ids.size():
		var d: float = ship_pos.distance_squared_to(pos[i])
		if d < best_d or (d <= best_d and (best == 0 or EntityId.slot(ids[i]) < EntityId.slot(best))):
			best = ids[i]
			best_d = d
	return best


## The landing law's view of a ship (`ShipSnapshot`, 05 s5.5): basis x right, y up, z = -forward; `bp` supplies the class
## def, world rules and flight_common; `ground_h` = Terrain.height_at(p). Pure (GD-55).
static func ship_snapshot(out: ShipSnapshot, fwd: Vector3, up: Vector3, p: Vector3, v: Vector3, ground_h: float,
		bp: BridgeParams) -> void:
	out.b = Basis(fwd.cross(up), up, -fwd)
	out.p = p
	out.v = v
	out.a_thrust = bp.ship.a_thrust * Kinematics.ceiling_efficiency(p.length() - Sphere.PLANET_RADIUS, bp.rules)
	out.eff_fade_start = bp.gains.common.eff_fade_start
	out.bounding_radius = bp.ship.bounding_radius
	out.v_cruise = bp.ship.v_cruise
	out.ground_h = ground_h
	out.lift_mps = 0.0
	out.tti_s = INF
