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
const S_UP: int = 4              ## `sub`: the climb-out from the stage's structure (the low-layer lock is held until LAUNCH ends)
const S_AROUND: int = 5          ## `sub`: the final leg was abandoned (too high / fast at the hand-over): away from the structure at the band
const B_DROP: int = 4            ## bflags: the unload / delivery stage (clear: the load / hook stage)
const B_DELIVERED: int = 8       ## bflags: SALVAGE_DELIVERED named this ship (set by the brain's `on_salvage`)

var hp: HaulerParams
var prm: DartParams
var modes: DartModes
var terrain: Terrain
var v_cruise: float = 0.0
var stats_picks: int = 0         ## stage choices (Extractor / Refinery / wreck: each one structure or wreck list scan)
var stats_orders: int = 0        ## TOW orders the AUTO scan submitted
var lane: HaulerLane
var _ids: PackedInt32Array = PackedInt32Array([0])


func _init(params: HaulerParams, dart: DartParams, m: DartModes, t: Terrain, cruise: float) -> void:
	hp = params
	prm = dart
	modes = m
	terrain = t
	v_cruise = cruise
	lane = HaulerLane.new(params.lane_clear_m)


## A Hauler in no stage with room in its hold that the pipeline would send up first (low and slow: placed, at rest, released
## in a hover) starts its load where it is instead (R0 A-186.1). `ext` = the worthwhile Extractor whose load reach holds it
## (the sim is loading it already), else, for an empty hold, the Extractor the ferry would choose. At rest on the ground in
## the reach: the stay in place (S_DOWN, the lock). Otherwise, with the Extractor's spot inside the hand-over distance, the
## ship not `_hot` and the lock open: L4 from here (S_GO, the lock), no takeoff and no leg. True when a stage was started.
## Two structure scans at most, only where a takeoff would follow.
func resume(id: int, s: int, view: SimView, st: AiState, tick: int) -> bool:
	var p: Vector3 = view.pos(id)
	var v: Vector3 = view.vel(id)
	var agl: float = p.length() - Sphere.PLANET_RADIUS - st.ground_h[s]
	if st.sub[s] != 0 or st.target[s] != 0 or view.cargo(id) >= hp.cargo_cap - 0.5 or v.length() >= prm.launch_max_speed or agl >= prm.launch_climb_agl:
		return false
	stats_picks += 1
	var ext: int = HaulerPicker.extractor_at(id, view, hp)
	var rest: bool = ext != 0 and v.length() <= hp.touch_tol and agl - modes.landing.def.bounding_radius <= hp.touch_tol
	if ext == 0 and view.cargo(id) <= 0.5:
		ext = HaulerPicker.pick_extractor(id, view, hp, st, v_cruise)
	if ext == 0 or not (rest or _hand_open(id, s, ext, p, v, agl, view, st, tick)):
		return false
	st.set_target(s, ext)
	st.bflags[s] &= ~B_DROP
	if rest:
		st.goal[s] = p
	else:
		modes.landing.begin_point(id, _beside(id, ext, view), st, LandingController.Phase.TRANSITION)   # `goal` = the spot
	st.sub[s] = S_DOWN if rest else S_GO
	lane.take(id, st)
	return true


# True when the ship can hand over to L4 on the spot beside `ext` from where it is: inside the hand-over distance, not `_hot`,
# and the structure's lock open.
func _hand_open(id: int, s: int, ext: int, p: Vector3, v: Vector3, agl: float, view: SimView, st: AiState, tick: int) -> bool:
	var spot: Vector3 = _beside(id, ext, view)
	if Guidance.ground_dist(p, spot) > modes.landing.prm.transition_dist_m * hp.hand_over_frac or _hot(p, v, agl):
		return false
	lane.sync(st, st.cls[s], tick)
	return lane.open(id, ext, p, spot, view, st)


# No hand-over to L4 from this state: the ground speed is above `fast_cap_mult` x the L4 speed cap (L4 brakes a slower ship
# in the hand-over distance; a climb or a sink is its vertical law's), or the ship is above `hand_agl_mult` x the landing
# floor height (L5 sinks the rest: sink_gain, sink_max).
func _hot(p: Vector3, v: Vector3, agl: float) -> bool:
	var g: LandingParams = modes.landing.prm
	var up: Vector3 = p.normalized()
	return (v - up * v.dot(up)).length() > g.transition_speed_cap * hp.fast_cap_mult \
		or agl > (g.hover_agl_m + modes.landing.def.bounding_radius) * hp.hand_agl_mult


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
		var _f: bool = AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	var r: int = ferry(id, s, head.target, view, st, tick)
	return r if r != AiTag.Tag.NONE else modes.think_patrol(id, s, m, null, -1, view, st, tick)


## The ferry cycle (05 s6.5 FERRY_PICK -> LOAD -> FERRY_DROP): `fixed` = the ordered Extractor (0: the choice point).
## NONE when there is nothing to carry or nowhere to take it.
func ferry(id: int, s: int, fixed: int, view: SimView, st: AiState, tick: int) -> int:
	if st.sub[s] == S_DOWN and not modes.landing.on_point(id, view, st, hp.touch_tol):
		_idle(s, st)   # knocked off the point (a possession): fly the leg again
	var down: bool = st.sub[s] == S_DOWN
	var flip: bool = st.sub[s] != S_GO and not down and (view.cargo(id) > 0.5) != ((st.bflags[s] & B_DROP) != 0)   # loaded / emptied since the pick
	if down and _stage_ok(id, s, view, st):
		return _ground(id, s, view, st)
	if flip or st.target[s] == 0 or st.goal[s] == Vector3.ZERO or not _stage_ok(id, s, view, st):
		_idle(s, st)
		var retry: int = prm.choice_period * prm.think_ticks
		if st.timer[s] != 0.0 and tick - roundi(st.timer[s]) < retry:
			return AiTag.Tag.NONE   # nothing to carry a moment ago: ask again on the choice period
		if not _stage(id, s, fixed, view, st):
			st.timer[s] = float(tick)
			st.set_target(s, 0)
			return AiTag.Tag.NONE
		st.timer[s] = 0.0
	return _go(id, s, view, st, tick)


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
	_idle(s, st)   # a new stage: `_go` flies the leg to the spot
	st.goal[s] = view.pos(t)   # the structure until the final leg takes the lock and chooses its spot
	return true


func _go(id: int, s: int, view: SimView, st: AiState, tick: int) -> int:
	var m: int = AiTag.Tag.FERRY_DROP if (st.bflags[s] & B_DROP) != 0 else AiTag.Tag.FERRY_PICK
	var _r: int = _leg(id, s, st.target[s], prm.cruise_agl, prm.cruise_speed if (st.bflags[s] & B_DROP) == 0 else hp.v_loaded, m, view, st, tick)
	if st.sub[s] == S_GO and modes.landing.on_point(id, view, st, hp.touch_tol):
		st.sub[s] = S_DOWN
		return AiTag.Tag.LOAD if m == AiTag.Tag.FERRY_PICK else m
	return m


# The ground point beside structure `sid` on the side the ship comes from (the lock leaves one Hauler per structure, so the
# spot is never shared; the leg runs from outside, so it never crosses the footprint).
func _beside(id: int, sid: int, view: SimView) -> Vector3:
	return HaulerPicker.beside(sid, view, hp, terrain, HaulerPicker.spot_toward(sid, view.pos(id), view))


## One approach to `sid` (a structure; a wreck or an open pad with its point `at`): cruise to the lock distance, take the
## low-layer lock (`HaulerLane`) or hold on the ring at the band (`_approach`), then the final leg to the point (`_final`).
## `sub`: 0 outside / holding, S_FLY holding the lock. Every descent of the brain goes through here or `capture`.
func _leg(id: int, s: int, sid: int, band: float, speed: float, m: int, view: SimView, st: AiState, tick: int, at: Vector3 = Vector3.ZERO) -> int:
	if st.sub[s] != S_GO and st.sub[s] != S_FLY:
		if not _approach(id, s, sid, at, band, speed, m, view, st, tick):
			return m
		st.sub[s] = S_FLY
	return _final(id, s, st.goal[s], band, speed, m, view, st)


# True when this think took the lock of `sid` (`goal` = the point: `at`, or for a structure the spot beside it); else the
# flight command is set: toward the ring at the band, away after a go-around, or the hold on the ring.
func _approach(id: int, s: int, sid: int, at: Vector3, band: float, speed: float, m: int, view: SimView, st: AiState, tick: int) -> bool:
	var p: Vector3 = view.pos(id)
	var d: float = Guidance.ground_dist(p, view.pos(sid))
	var ring: float = modes.landing.prm.gate_dist_m * hp.lock_frac
	var out: Vector3 = -Guidance.toward(p, view.pos(sid), p.normalized())   # away from it
	var dir: Vector3 = -out
	var h: float = band
	if st.sub[s] == S_AROUND and d < modes.landing.prm.gate_dist_m * hp.around_frac:
		dir = out   # away on the glide height: back low from there
		h = _glide_h(d, band, modes.landing)
	elif d <= ring:
		_idle(s, st)   # a go-around is far enough out: the lock is free, the leg asks again
		if modes.choice_due(s, tick) or d < ring - hp.hold_band_m:   # a ship that started inside the ring (a hooked tow) asks at every think
			lane.sync(st, st.cls[s], tick)
			var spot: Vector3 = at if at != Vector3.ZERO else _beside(id, sid, view)
			if lane.open(id, sid, p, spot, view, st):
				st.goal[s] = spot
				lane.take(id, st)
				return true
		dir = (p.normalized().cross(out) - out * clampf((d - ring) / hp.hold_band_m, -1.0, 1.0)).normalized()   # the ring: one way round, back onto it
		h = minf(band, p.length() - Sphere.PLANET_RADIUS - st.ground_h[s])
	else:
		_idle(s, st)
	var _m: int = modes.fly(id, s, dir, h, view, st, m, speed)
	return false


# The glide slope's height at ground distance `d` from the spot: level at the landing floor height inside the level-off distance
# (the band law lags it), the band at most.
func _glide_h(d: float, band: float, lp: LandingPilot) -> float:
	var floor_agl: float = lp.prm.hover_agl_m + lp.def.bounding_radius
	return clampf(floor_agl + (d - lp.prm.gate_dist_m * hp.level_off_frac) * lp.prm.tan_glide, floor_agl, band)


## The final leg to the ground point `at` (05 s6.5: "land using L4-L6"): level flight on the shaped pipeline (Separation, the
## deck floor, PULL_UP off) in the approach schedule of the landing block (the glide slope's height, the speed falling to
## `approach_min_speed_mps` at `transition_dist_m`), then the hand-over to the landing law at L4 TRANSITION. No gate circuit.
## The lock is held; `_hot` at the hand-over it ends in S_AROUND (away on the glide height, the lock kept until it is out).
func _final(id: int, s: int, at: Vector3, band: float, speed: float, m: int, view: SimView, st: AiState) -> int:
	var lp: LandingPilot = modes.landing
	if st.sub[s] != S_GO:
		var p: Vector3 = view.pos(id)
		var d: float = Guidance.ground_dist(p, at)
		var g: LandingParams = lp.prm
		var hand: float = g.transition_dist_m * hp.hand_over_frac   # the hand-over: the flight is already at its approach speed and height
		if d > hand or _hot(p, view.vel(id), p.length() - Sphere.PLANET_RADIUS - st.ground_h[s]):
			if d <= hand:   # no hand-over from here: away from the structure, then the lock again
				st.sub[s] = S_AROUND
				return modes.fly(id, s, -Guidance.toward(p, view.pos(st.target[s]), p.normalized()), _glide_h(d, band, lp), view, st, m, speed)
			st.sub[s] = S_FLY
			var k: float = clampf((d - g.transition_dist_m) / g.gate_dist_m * hp.ramp_gain, 0.0, 1.0)   # the speed loop is slow (kp_speed): the ramp to the approach speed starts early
			var h: float = _glide_h(d, band, lp)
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
	st.sub[s] = S_UP   # the lock is held through the climb-out; `release` (after LAUNCH) frees it and the next stage is chosen
	st.home[s] = view.pos(id)
	return AiTag.Tag.LAUNCH


# No stage step is running: `sub` 0 and no lock (every way out of a locked step goes through here, the order edge or `clear_slot`).
func _idle(s: int, st: AiState) -> void:
	st.sub[s] = 0
	HaulerLane.drop(st, s)


## The climb-out is over (LAUNCH ended): the low-layer lock is free, and the stage's structure too unless `keep` (a tow's
## climb-out from the wreck: `target` is already the Refinery).
func release(s: int, st: AiState, keep: bool = false) -> void:
	if st.sub[s] == S_UP:
		_idle(s, st)
		if not keep:
			st.set_target(s, 0)
			st.goal[s] = Vector3.ZERO


## A lock holder flown by a player or an overlay (`DartBrain.B_RESUMED`, every act tick) leaves its stage step and its lock,
## unless it still stands on its point; released, its leg asks for the lock again.
func interrupted(id: int, s: int, view: SimView, st: AiState) -> void:
	if st.sub[s] != S_DOWN or not modes.landing.on_point(id, view, st, hp.touch_tol):
		_idle(s, st)


## HAUL / TOW head (05 s6.5 TOW): the landing on the wreck (the sim hooks it inside `salvage_hook_m`, W6), the takeoff,
## the loaded flight to a Refinery at `v_cruise_loaded`, the landing beside it (the sim delivers inside its reach, W8),
## and the head's end: complete on SALVAGE_DELIVERED, fail (INVALID_TARGET) when the wreck is gone or another ship's.
func tow(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	var w: int = head.target
	if (st.bflags[s] & B_DELIVERED) != 0:
		if st.sub[s] == S_GO or st.sub[s] == S_FLY:
			return _takeoff(id, s, view, st)   # delivered in the low layer: the climb-out under the lock first, then the head
		var _c: bool = AiBrain.end_head(id, st, sink)
		return _after(id, s, m, view, st, tick)
	var hooked: bool = w != 0 and view.alive(w) and (view.flags(w) & EntityStore.F_TETHERED) != 0
	if w == 0 or not view.alive(w) or (hooked and view.link(w) != id):
		var _f: bool = AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if not hooked and modes.choice_due(s, tick) and HaulerPicker.wreck_expires(id, w, view, hp, v_cruise):   # R0 A-186.2: it cannot be delivered in time
		var _x: bool = AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if not hooked:
		if (st.bflags[s] & B_DROP) != 0:   # the tow was lost: hook it again
			st.bflags[s] &= ~B_DROP
			_idle(s, st)
		return _hook(id, s, w, view, st, tick)
	if (st.bflags[s] & B_DROP) == 0:
		return _hooked(id, s, m, view, st, tick)
	return _haul(id, s, m, view, st, tick)


# The order is over: the next think flies the AUTO job; this one holds the AUTO patrol.
func _after(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	_idle(s, st)
	st.set_target(s, 0)
	return modes.think_patrol(id, s, m, null, -1, view, st, tick)


# The attach (05 s6.5 TOW "descend to the wreck, hover"): the leg, under the lock as any descent (HB1), to the point `hover_m`
# (`hook_hover_frac` x salvage_hook_m, centre distance W6) above the wreck less the ship's rest height, then L4 holds it over
# the wreck and L5 sinks until the sim hooks.
func _hook(id: int, s: int, w: int, view: SimView, st: AiState, tick: int) -> int:
	var wp: Vector3 = view.pos(w)
	return _leg(id, s, w, prm.cruise_agl, prm.cruise_speed, AiTag.Tag.TOW, view, st, tick, wp + wp.normalized() * maxf(hp.hover_m - modes.landing.def.bounding_radius, 0.0))


# The first think after the hook: the Refinery to take it to, then the takeoff (LAUNCH, the thrust hover climbs out under
# the lock it hooked with: S_UP, `release(keep)`).
func _hooked(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = HaulerPicker.pick_refinery(id, view, hp, st, 0) if modes.choice_due(s, tick) or st.sub[s] == S_GO else 0
	stats_picks += 1
	if ref == 0:
		_idle(s, st)
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)   # no Refinery known: hold the tow on the patrol
	st.set_target(s, ref)
	st.bflags[s] |= B_DROP
	return _takeoff(id, s, view, st)


# The loaded leg: cruise at `v_cruise_loaded` in the tow band toward the Refinery, the landing beside it from the gate.
func _haul(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = st.target[s]
	if not hp.friendly(hp.refinery, ref, id, view):
		st.bflags[s] &= ~B_DROP   # lost: choose again at the next think
		_idle(s, st)
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)
	return _leg(id, s, ref, hp.tow_agl, hp.v_loaded, AiTag.Tag.TOW, view, st, tick)   # W8 delivers inside radius + salvage_deliver_m


## HAUL / CAPTURE head (05 s6.5 CAPTURE): the landing on the open pad (`begin_open`: the pad's team is no reason to
## abort; a pad occupied by another ship holds / goes around, as any landing); the stay is `HaulerBrain._think_docked`.
## Fails with INVALID_TARGET when the station is gone or no open pad; completes when its team is this ship's.
func capture(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	var r: int = head.target
	var d: int = view.def_id(r) if r != 0 else -1
	if r == 0 or not view.alive(r) or d < 0 or d >= hp.open_pad.size() or hp.open_pad[d] != 1:
		var _f: bool = AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)
		return _after(id, s, m, view, st, tick)
	if view.team(r) == view.team(id):
		var _c: bool = AiBrain.end_head(id, st, sink)
		return _after(id, s, m, view, st, tick)
	st.hp_mark[s] = view.hp01(id)   # the stay's hull baseline (the take-off-and-evade rule reads it)
	if st.sub[s] != S_GO:   # the pad landing starts under the lock, as any descent (HB1)
		if not _approach(id, s, r, view.pos(r), prm.cruise_agl, prm.cruise_speed, AiTag.Tag.CAPTURE, view, st, tick):
			return AiTag.Tag.CAPTURE
		modes.landing.begin_open(id, r, st)
		st.sub[s] = S_GO
	modes.landing.think(id, view, st)
	return AiTag.Tag.CAPTURE
