class_name HaulerJobs extends RefCounted
## The Hauler's jobs (05 s6.5, AI-15), called by `HaulerBrain` once per think. Per-ship state is `AiState` only:
## `sub` = S_GO (a point or pad landing is running: LandingPilot) / S_DOWN (touched down: load or unload) / 0 (flying or
## planning), `target` = the structure of the stage (Extractor, Refinery; for a TOW the Refinery once the wreck is hooked,
## the wreck itself is the head's `target`), `bflags` B_DROP (the unload / delivery stage) and B_DELIVERED, `goal` = the
## landing point, `home` = the takeoff point. Modes: FERRY_PICK (to the Extractor), LOAD (down, loading), FERRY_DROP
## (to the Refinery and unloading), TOW (down on the wreck, then the loaded flight and the landing beside the Refinery),
## CAPTURE (the landing on the open pad). The sim does the loading, unloading, hooking, delivery and capture (I4, I5, W6,
## W8, R1); the brain takes the ship to the right ground point, waits, takes off, and completes or fails the head order
## (C4 / C5 through `CommandSink`, R0 B.20 A-108: HAUL / TOW completes on SALVAGE_DELIVERED, fails with INVALID_TARGET
## when the wreck dies first or another ship hooks it). It never completes a RETURN head (Docking does, A-167).
## Ferry and tow ground points are `HaulerPicker.beside` (inside the sim reach); a takeoff is the Dart family's LAUNCH.

const S_GO: int = 1              ## `sub`: a landing is running
const S_DOWN: int = 2            ## `sub`: touched down on the stage's point
const S_FLY: int = 3             ## `sub`: the final approach leg (inside the gate distance) on the shaped pipeline, PULL_UP off
const B_DROP: int = 4            ## bflags: the unload / delivery stage (clear: the load / hook stage)
const B_DELIVERED: int = 8       ## bflags: SALVAGE_DELIVERED named this ship (set by the brain's `on_salvage`)

var hp: HaulerParams
var prm: DartParams
var modes: DartModes
var terrain: Terrain
var v_cruise: float = 0.0
var stats_picks: int = 0         ## stage choices (Extractor / Refinery / wreck: each one structure or wreck list scan)
var stats_orders: int = 0        ## TOW orders the AUTO scan submitted
const _NEXT: PackedInt32Array = [0, 1, 7, 2, 6, 3, 5, 4]   ## spot offsets by preference
var _ids: PackedInt32Array = PackedInt32Array([0])


func _init(params: HaulerParams, dart: DartParams, m: DartModes, t: Terrain, cruise: float) -> void:
	hp = params
	prm = dart
	modes = m
	terrain = t
	v_cruise = cruise


## AUTO: scan for a wreck to tow while unloaded and not committed to a landing (TOW_SCAN, on the choice period), else the
## ferry cycle; nothing to ferry: the AUTO patrol around home.
func auto(id: int, s: int, m: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	var committed: bool = st.sub[s] == S_DOWN or (st.sub[s] == S_GO and st.land_phase[s] > LandingController.Phase.TRANSIT)
	if not committed and view.cargo(id) <= 0.5 and modes.choice_due(s, tick) and _scan_tow(id, s, view, st, sink, tick):
		return m   # the TOW order is on its way (step 1 of the next tick): the next think follows it
	var r: int = ferry(id, s, 0, view, st, tick)
	return r if r != AiTag.Tag.NONE else modes.think_patrol(id, s, m, null, -1, view, st, tick)


# One TOW order for this ship through the owner's slot (the Commander's own path: validated, rate-limited); a wreck has a
# stable id, so a rejected order is simply tried again on the next choice think.
func _scan_tow(id: int, s: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> bool:
	stats_picks += 1
	var w: int = HaulerPicker.pick_wreck(id, view, hp, modes.picture, st, v_cruise, tick)
	if w == 0:
		return false
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HAUL, w)
	spec.haul_mode = OrderSpec.HaulMode.TOW
	_ids[0] = id
	stats_orders += 1
	var ok: bool = sink.submit(Command.order(view.owner(id), _ids, spec)).code == CommandResult.Code.ACCEPTED
	st.set_target(s, w if ok else 0)   # the claim: the Haulers thinking after this one in the batch scan around it
	return ok


## HAUL / FERRY head: the ferry cycle on the ordered Extractor (never completes); fails with INVALID_TARGET when it is gone;
## nothing to carry: the AUTO patrol.
func ferry_order(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	if head.target != 0 and not view.alive(head.target):
		var _f: bool = sink.fail_head(id, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	var r: int = ferry(id, s, head.target, view, st, tick)
	return r if r != AiTag.Tag.NONE else modes.think_patrol(id, s, m, null, -1, view, st, tick)


## The ferry cycle (05 s6.5 FERRY_PICK -> LOAD -> FERRY_DROP): `fixed` = the ordered Extractor (0: the choice point).
## NONE when there is nothing to carry or nowhere to take it.
func ferry(id: int, s: int, fixed: int, view: SimView, st: AiState, tick: int) -> int:
	if st.sub[s] == S_DOWN and not modes.landing.on_point(id, view, st, hp.touch_tol):
		st.sub[s] = 0   # knocked off the point (a possession): fly the leg again
	var down: bool = st.sub[s] == S_DOWN
	var flip: bool = st.sub[s] != S_GO and not down and (view.cargo(id) > 0.5) != ((st.bflags[s] & B_DROP) != 0)   # loaded / emptied since the pick
	if down and _stage_ok(id, s, view, st):
		return _ground(id, s, view, st)
	if flip or st.target[s] == 0 or st.goal[s] == Vector3.ZERO or not _stage_ok(id, s, view, st):
		st.sub[s] = 0
		var retry: int = prm.choice_period * prm.think_ticks
		if st.timer[s] != 0.0 and tick - roundi(st.timer[s]) < retry:
			return AiTag.Tag.NONE   # nothing to carry a moment ago: ask again on the choice period
		if not _stage(id, s, fixed, view, st):
			st.timer[s] = float(tick)
			st.set_target(s, 0)
			return AiTag.Tag.NONE
		st.timer[s] = 0.0
	return _go(id, s, view, st)


# The stage in progress (a landing or a stay) holds while its structure lives and still has something to give or take.
func _stage_ok(id: int, s: int, view: SimView, st: AiState) -> bool:
	var t: int = st.target[s]
	if t == 0 or not view.alive(t):
		return false
	if (st.bflags[s] & B_DROP) != 0:
		return hp.friendly(hp.refinery, t, id, view)
	return hp.friendly(hp.extractor, t, id, view) and (view.cargo(t) >= hp.min_buffer01 * hp.cargo_cap or view.cargo(id) > 0.5)


func _stage(id: int, s: int, fixed: int, view: SimView, st: AiState) -> bool:
	var t: int = 0
	var loaded: bool = view.cargo(id) > 0.5
	stats_picks += 1
	if loaded:
		t = HaulerPicker.pick_refinery(id, view, hp, st, st.target[s] if (st.bflags[s] & B_DROP) == 0 else 0)
	elif fixed == 0:
		t = HaulerPicker.pick_extractor(id, view, hp, st, v_cruise)
	elif hp.friendly(hp.extractor, fixed, id, view) and view.cargo(fixed) >= hp.min_buffer01 * hp.cargo_cap:
		t = fixed
	if t == 0:
		return false
	st.set_target(s, t)
	st.bflags[s] = (st.bflags[s] | B_DROP) if loaded else (st.bflags[s] & ~B_DROP)
	st.sub[s] = 0   # a new stage: `_go` flies the leg to the spot
	st.goal[s] = _beside(id, t, view, st)   # the spot (its terrain height) is chosen once per stage
	return true


func _go(id: int, s: int, view: SimView, st: AiState) -> int:
	var m: int = AiTag.Tag.FERRY_DROP if (st.bflags[s] & B_DROP) != 0 else AiTag.Tag.FERRY_PICK
	var _r: int = _leg(id, s, st.goal[s], prm.cruise_agl, prm.cruise_speed if (st.bflags[s] & B_DROP) == 0 else hp.v_loaded, m, view, st)
	if st.sub[s] == S_GO and modes.landing.on_point(id, view, st, hp.touch_tol):
		st.sub[s] = S_DOWN
		return AiTag.Tag.LOAD if m == AiTag.Tag.FERRY_PICK else m
	return m


# The ground point beside structure `sid`: the first of its 8 spots (from this ship's side on) that no other Hauler holds. A
# spot is held by a ship whose stage `target` is `sid` and whose `goal` lies on it (`spot_toward`): occupancy is derived from
# `AiState` here, once per stage, so a restored driver (S4) picks the same spot. Gated by `target_count`, so a structure
# nobody else targets costs no scan.
func _beside(id: int, sid: int, view: SimView, st: AiState) -> Vector3:
	var near: int = HaulerPicker.spot_toward(sid, view.pos(id), view)
	var held: int = 0
	var me: int = EntityId.slot(id)
	var n: int = EntityId.slot(sid)
	if st.target_count[n] > (1 if st.target[me] == sid else 0):
		for o: int in st.target.size():
			if o != me and st.target[o] == sid and st.goal[o] != Vector3.ZERO and st.cls[o] == st.cls[me]:
				held |= 1 << HaulerPicker.spot_toward(sid, st.goal[o], view)
	var pick: int = near   # all eight held: share the nearest
	for k: int in 8:
		var j: int = (near + _NEXT[k]) & 7   # the side it comes from first, then outward
		if (held & (1 << j)) == 0:
			pick = j
			break
	return HaulerPicker.beside(sid, view, hp, terrain, pick)


## One approach leg to the ground point `at` (05 s6.5: "land using L4-L6"): level flight on the shaped pipeline (Separation,
## the deck floor, PULL_UP) in the approach schedule of the landing block (the glide slope's height, the speed falling to
## `approach_min_speed_mps` at `transition_dist_m`), then the hand-over to the landing law at L4 TRANSITION. No gate circuit.
func _leg(id: int, s: int, at: Vector3, band: float, speed: float, m: int, view: SimView, st: AiState) -> int:
	var lp: LandingPilot = modes.landing
	if st.sub[s] != S_GO:
		var p: Vector3 = view.pos(id)
		var d: float = Guidance.ground_dist(p, at)
		var g: LandingParams = lp.prm
		var floor_agl: float = g.hover_agl_m + lp.def.bounding_radius
		var agl: float = p.length() - Sphere.PLANET_RADIUS - st.ground_h[s]
		var hand: float = g.transition_dist_m * hp.hand_over_frac   # the hand-over: half the L4 distance, the flight is already at its approach speed and height
		var fast: bool = view.vel(id).length() > g.transition_speed_cap * hp.fast_cap_mult   # L4 brakes a ship this slow in its distance
		if d > hand or agl > floor_agl + hand * g.tan_glide or fast:
			st.sub[s] = S_FLY if d <= g.gate_dist_m else 0   # too high or too fast at the hand-over: on past the point, round again
			var k: float = clampf((d - g.transition_dist_m) / g.gate_dist_m * hp.ramp_gain, 0.0, 1.0)   # the speed loop is slow (kp_speed): the ramp to the approach speed starts early
			var h: float = clampf(floor_agl + (d - g.gate_dist_m * hp.level_off_frac) * g.tan_glide, floor_agl, band)   # the glide slope, level at the floor height inside half the gate distance (the band law lags it)
			var dir: Vector3 = Guidance.toward(p, at, p.normalized()) if d > hand else view.vel(id).normalized()
			return modes.fly(id, s, dir, h, view, st, m, lerpf(g.transition_speed_cap + g.transition_exit_hspeed, speed, k))
		lp.begin_point(id, at, st, LandingController.Phase.TRANSITION)
		st.sub[s] = S_GO
	lp.think(id, view, st)
	return m


# The stage's work is done: the unload emptied the hold, or the load filled it or drained the buffer (the structure lost
# ends it too).
func _stage_done(id: int, t: int, drop: bool, view: SimView) -> bool:
	var c: float = view.cargo(id)
	if drop:
		return c < 0.5 or not view.alive(t)
	return not view.alive(t) or c >= hp.cargo_cap - 0.5 or (c > 0.5 and view.cargo(t) < 0.5)


# Down on the stage's point (thrust 0, the sim moves the Ice) until the stage is done; then the takeoff (LAUNCH) and the
# next stage.
func _ground(id: int, s: int, view: SimView, st: AiState) -> int:
	if not _stage_done(id, st.target[s], (st.bflags[s] & B_DROP) != 0, view):
		return AiTag.Tag.FERRY_DROP if (st.bflags[s] & B_DROP) != 0 else AiTag.Tag.LOAD
	return _takeoff(id, s, view, st)


func _takeoff(id: int, s: int, view: SimView, st: AiState) -> int:
	st.sub[s] = 0
	st.set_target(s, 0)   # the next stage is chosen after the climb-out
	st.goal[s] = Vector3.ZERO
	st.home[s] = view.pos(id)
	return AiTag.Tag.LAUNCH


## HAUL / TOW head (05 s6.5 TOW): the landing on the wreck (the sim hooks it inside `salvage_hook_m`, W6), the takeoff,
## the loaded flight to a Refinery at `v_cruise_loaded`, the landing beside it (the sim delivers inside its reach, W8),
## and the head's end: complete on SALVAGE_DELIVERED, fail (INVALID_TARGET) when the wreck is gone or another ship's.
func tow(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	var w: int = head.target
	if (st.bflags[s] & B_DELIVERED) != 0:
		var _c: bool = sink.complete_head(id)
		return _after(id, s, m, view, st, tick)
	var hooked: bool = w != 0 and view.alive(w) and (view.flags(w) & EntityStore.F_TETHERED) != 0
	if w == 0 or not view.alive(w) or (hooked and view.link(w) != id):
		var _f: bool = sink.fail_head(id, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if not hooked and modes.choice_due(s, tick) and HaulerPicker.wreck_expires(id, w, view, hp, v_cruise):   # R0 A-186.2: it cannot be delivered in time
		var _x: bool = sink.fail_head(id, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if not hooked:
		if (st.bflags[s] & B_DROP) != 0:   # the tow was lost: hook it again
			st.bflags[s] &= ~B_DROP
			st.sub[s] = 0
		return _hook(id, s, w, view, st)
	if (st.bflags[s] & B_DROP) == 0:
		return _hooked(id, s, m, view, st, tick)
	return _haul(id, s, m, view, st, tick)


# The order is over: the next think flies the AUTO job; this one holds the AUTO patrol.
func _after(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	st.sub[s] = 0
	st.set_target(s, 0)
	return modes.think_patrol(id, s, m, null, -1, view, st, tick)


# The attach (05 s6.5 TOW "descend to the wreck, hover"): the leg to the point `hover_m` (`hook_hover_frac` x salvage_hook_m, centre
# distance W6) above the wreck less the ship's rest height, then L4 holds it over the wreck and L5 sinks until the sim hooks.
func _hook(id: int, s: int, w: int, view: SimView, st: AiState) -> int:
	var wp: Vector3 = view.pos(w)
	var at: Vector3 = st.goal[s] if st.sub[s] == S_GO else wp + wp.normalized() * maxf(hp.hover_m - modes.landing.def.bounding_radius, 0.0)
	return _leg(id, s, at, prm.cruise_agl, prm.cruise_speed, AiTag.Tag.TOW, view, st)


# The first think after the hook: the Refinery to take it to, then the takeoff (LAUNCH, the thrust hover climbs out).
func _hooked(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = HaulerPicker.pick_refinery(id, view, hp, st, 0) if modes.choice_due(s, tick) or st.sub[s] == S_GO else 0
	stats_picks += 1
	if ref == 0:
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)   # no Refinery known: hold the tow on the patrol
	st.set_target(s, ref)
	st.bflags[s] |= B_DROP
	st.sub[s] = 0
	st.goal[s] = _beside(id, ref, view, st)
	st.home[s] = view.pos(id)
	return AiTag.Tag.LAUNCH


# The loaded leg: cruise at `v_cruise_loaded` in the tow band toward the Refinery, the landing beside it from the gate.
func _haul(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = st.target[s]
	if not hp.friendly(hp.refinery, ref, id, view):
		st.bflags[s] &= ~B_DROP   # lost: choose again at the next think
		st.sub[s] = 0
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)
	return _leg(id, s, st.goal[s], hp.tow_agl, hp.v_loaded, AiTag.Tag.TOW, view, st)   # W8 delivers inside radius + salvage_deliver_m


## HAUL / CAPTURE head (05 s6.5 CAPTURE): the landing on the open pad (`begin_open`: the pad's team is no reason to
## abort; a pad occupied by another ship holds / goes around, as any landing); the stay is `HaulerBrain._think_docked`.
## Fails with INVALID_TARGET when the station is gone or no open pad; completes when its team is this ship's.
func capture(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	var r: int = head.target
	var d: int = view.def_id(r) if r != 0 else -1
	if r == 0 or not view.alive(r) or d < 0 or d >= hp.open_pad.size() or hp.open_pad[d] != 1:
		var _f: bool = sink.fail_head(id, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if view.team(r) == view.team(id):
		var _c: bool = sink.complete_head(id)
		return _after(id, s, m, view, st, tick)
	st.hp_mark[s] = view.hp01(id)   # the stay's hull baseline (the take-off-and-evade rule reads it)
	if m != AiTag.Tag.CAPTURE or st.sub[s] != S_GO:
		modes.landing.begin_open(id, r, st)
		st.sub[s] = S_GO
	modes.landing.think(id, view, st)
	return AiTag.Tag.CAPTURE
