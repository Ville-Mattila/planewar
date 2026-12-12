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
const B_DROP: int = 4            ## bflags: the unload / delivery stage (clear: the load / hook stage)
const B_DELIVERED: int = 8       ## bflags: SALVAGE_DELIVERED named this ship (set by the brain's `on_salvage`)

var hp: HaulerParams
var prm: DartParams
var modes: DartModes
var terrain: Terrain
var v_cruise: float = 0.0
var stats_picks: int = 0         ## stage choices (Extractor / Refinery / wreck: each one structure or wreck list scan)
var stats_orders: int = 0        ## TOW orders the AUTO scan submitted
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
	if not committed and view.cargo(id) <= 0.5 and modes.choice_due(s, tick) and _scan_tow(id, view, sink, tick):
		return m   # the TOW order is on its way (step 1 of the next tick): the next think follows it
	var r: int = ferry(id, s, 0, view, st, tick)
	return r if r != AiTag.Tag.NONE else modes.think_patrol(id, s, m, null, -1, view, st, tick)


# One TOW order for this ship through the owner's slot (the Commander's own path: validated, rate-limited); a wreck has a
# stable id, so a rejected order is simply tried again on the next choice think.
func _scan_tow(id: int, view: SimView, sink: CommandSink, tick: int) -> bool:
	stats_picks += 1
	var w: int = HaulerPicker.pick_wreck(id, view, hp, modes.picture, tick)
	if w == 0:
		return false
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HAUL, w)
	spec.haul_mode = OrderSpec.HaulMode.TOW
	_ids[0] = id
	stats_orders += 1
	return sink.submit(Command.order(view.owner(id), _ids, spec)).code == CommandResult.Code.ACCEPTED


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
	var sub: int = st.sub[s]
	if sub == S_DOWN and not modes.landing.on_point(id, view, st, hp.touch_tol):
		sub = 0   # knocked off the point (a possession): plan again
	if sub == S_DOWN and _stage_ok(id, s, view, st):
		return _ground(id, s, view, st)
	if sub != S_GO or not _stage_ok(id, s, view, st):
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
		t = HaulerPicker.pick_refinery(id, view, hp, st.target[s] if (st.bflags[s] & B_DROP) == 0 else 0)
	elif fixed == 0:
		t = HaulerPicker.pick_extractor(id, view, hp, v_cruise)
	elif hp.friendly(hp.extractor, fixed, id, view) and view.cargo(fixed) >= hp.min_buffer01 * hp.cargo_cap:
		t = fixed
	if t == 0:
		return false
	st.set_target(s, t)
	st.bflags[s] = (st.bflags[s] | B_DROP) if loaded else (st.bflags[s] & ~B_DROP)
	st.sub[s] = 0   # a new stage: `_go` begins its landing
	return true


func _go(id: int, s: int, view: SimView, st: AiState) -> int:
	var drop: bool = (st.bflags[s] & B_DROP) != 0
	if st.sub[s] != S_GO:
		modes.landing.begin_point(id, HaulerPicker.beside(st.target[s], view.pos(id), view, hp, terrain, s), st)
		st.sub[s] = S_GO
	modes.landing.think(id, view, st)
	if modes.landing.on_point(id, view, st, hp.touch_tol):
		st.sub[s] = S_DOWN
		return AiTag.Tag.FERRY_DROP if drop else AiTag.Tag.LOAD
	return AiTag.Tag.FERRY_DROP if drop else AiTag.Tag.FERRY_PICK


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


func _hook(id: int, s: int, w: int, view: SimView, st: AiState) -> int:
	if st.sub[s] != S_GO:
		modes.landing.begin_point(id, view.pos(w), st)
		st.sub[s] = S_GO
	modes.landing.think(id, view, st)
	return AiTag.Tag.TOW


# The first think after the hook: the Refinery to take it to, then the takeoff (LAUNCH, the thrust hover climbs out).
func _hooked(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = HaulerPicker.pick_refinery(id, view, hp, 0) if modes.choice_due(s, tick) or st.sub[s] == S_GO else 0
	stats_picks += 1
	if ref == 0:
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)   # no Refinery known: hold the tow on the patrol
	st.set_target(s, ref)
	st.bflags[s] |= B_DROP
	st.sub[s] = 0
	st.home[s] = view.pos(id)
	return AiTag.Tag.LAUNCH


# The loaded leg: cruise at `v_cruise_loaded` in the tow band toward the Refinery, the landing beside it from the gate.
func _haul(id: int, s: int, m: int, view: SimView, st: AiState, tick: int) -> int:
	var ref: int = st.target[s]
	if not hp.friendly(hp.refinery, ref, id, view):
		st.bflags[s] &= ~B_DROP   # lost: choose again at the next think
		st.sub[s] = 0
		return modes.think_patrol(id, s, m, null, -1, view, st, tick)
	var p: Vector3 = view.pos(id)
	if st.sub[s] != S_GO and Guidance.ground_dist(p, view.pos(ref)) < modes.landing.prm.gate_dist_m:
		modes.landing.begin_point(id, HaulerPicker.beside(ref, p, view, hp, terrain, s), st)
		st.sub[s] = S_GO
	if st.sub[s] == S_GO:
		modes.landing.think(id, view, st)
		return AiTag.Tag.TOW
	return modes.fly(id, s, Guidance.toward(p, view.pos(ref), p.normalized()), hp.tow_agl, view, st, AiTag.Tag.TOW, hp.v_loaded)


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
