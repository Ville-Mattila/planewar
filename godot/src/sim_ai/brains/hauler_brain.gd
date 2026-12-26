class_name HaulerBrain extends DartBrain
## The Hauler autopilot (05 s6.5, AI-15) on the DartBrain pipeline (docked check, one probe, PULL_UP, the RTB rule, shaping;
## act) with the jobs of `HaulerJobs`: AUTO = the ferry cycle FERRY_PICK -> LOAD -> FERRY_DROP (an Extractor outside any
## Refinery's pipe radius to a Refinery), TOW_SCAN (a free wreck near the Hauler, no visible enemy near it: a HAUL / TOW order
## for itself), the AUTO patrol when there is nothing to carry. Orders: HAUL (FERRY, TOW, CAPTURE), MOVE, PATROL, HOLD, RETURN.
## It never fights (`DartModes.engages` off) and is unarmed (the RTB rule has no ammo term). Landings on a ground point (the
## stage of a ferry or tow) and on an open pad (CAPTURE) are LandingPilot's (`begin_point`, `begin_open`); a takeoff is LAUNCH.
## CAPTURE: the landing, then DOCKED on the pad of another team until `SimView.team(relay)` is this ship's team (the head
## completes) or the order is replaced (it launches at once): no service comes on a pad of another team (R0 B.30 A-147,
## D14), so the paused-fuel exit of DockedMode is never taken there; the hull dropping by `capture_hp_drop` on the pad takes
## it off and fails the order. A RETURN head is completed by Docking (A-167), never here; HAUL / TOW completes on
## SALVAGE_DELIVERED (`on_salvage` flags the ship) and fails when the wreck is gone or another ship's (A-108).

const FLOWN_LOCK: int = DartBrain.B_RESUMED | HaulerLane.B_LOCK   ## bflags: a lock holder that is possessed or in an overlay

var hp: HaulerParams
var jobs: HaulerJobs
var _csink: CommandSink = null   ## the think's sink (the Dart pipeline's `_dispatch` takes none)


## The Hauler brain from content (`ap` = ap_hauler's dictionary); null when a required block or key is missing.
static func create(c: ContentSet, ap: Dictionary, def: ShipDef, t: Terrain, ring2_m: float = INF) -> HaulerBrain:
	var b: HaulerBrain = HaulerBrain.new()
	if not DartBrain.fill(b, c, ap, def, t, ring2_m, false, false):
		return null
	var p: HaulerParams = HaulerParams.from_content(c, ap, def)
	if p == null:
		return null
	b.hp = p
	b.modes.engages = false
	b.modes.landing.point_radius_m = p.point_radius
	b.jobs = HaulerJobs.new(p, b.prm, b.modes, t, def.v_cruise)
	return b


func think_batch(ids: PackedInt32Array, n: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	_csink = sink
	super(ids, n, view, st, sink, tick)


# A lock holder that a player or an overlay flies (the pipeline's act marks it every tick) gives its lock up (`interrupted`).
func act_batch(ids: PackedInt32Array, view: SimView, st: AiState, sink: CommandSink) -> void:
	super(ids, view, st, sink)
	for id: int in ids:
		var s: int = EntityId.slot(id)
		if (st.bflags[s] & FLOWN_LOCK) == FLOWN_LOCK:
			jobs.interrupted(id, s, view, st)


func think_one(id: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	_csink = sink
	super(id, view, st, sink, tick)


func bind_rng(rng: Rng) -> void:
	super(rng)
	jobs.lane.reset()   # bound on set_brain and after deserialize: the lane's index is rebuilt from the loaded AiState


# The first think of a Hauler with no order that is not docked: a load it can start where it is (`HaulerJobs.resume`, R0
# A-186.1: landed on its point, or in a hover beside it) replaces the Dart family's first takeoff; the rest is the pipeline's.
func _think(id: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	var s: int = EntityId.slot(id)
	if st.mode[s] == AiTag.Tag.NONE and view.dock_state(id) != DOCKED_STATE and view.order_head(id) == null:
		st.ground_h[s] = terrain.height_at(view.pos(id))
		if jobs.resume(id, s, view, st, tick):
			st.home[s] = view.pos(id)
			st.hp_mark[s] = view.hp01(id)
			st.mark_tick[s] = tick
			_mode(id, s, AiTag.Tag.LOAD if st.sub[s] == HaulerJobs.S_DOWN else AiTag.Tag.FERRY_PICK, st, sink, tick)
	super(id, view, st, sink, tick)


func hears_salvage() -> bool:
	return true


## SALVAGE_DELIVERED for this Hauler: its HAUL / TOW head completes at the next think (the wreck is freed without a DEATH).
func on_salvage(id: int, _ev: SimEvent, st: AiState) -> bool:
	var s: int = EntityId.slot(id)
	st.bflags[s] |= HaulerJobs.B_DELIVERED
	return true


func _dispatch(id: int, s: int, m: int, head: OrderSpec, kind: int, view: SimView, st: AiState, tick: int) -> int:
	if kind == -1:
		var _started: bool = jobs.resume(id, s, view, st, tick)
	if st.sub[s] != HaulerJobs.S_GO and st.sub[s] != HaulerJobs.S_DOWN and m != AiTag.Tag.RETURN \
			and _agl(id, s, view, st) < prm.launch_climb_agl and view.vel(id).length() < prm.launch_max_speed \
			and not (_stage_mode(m) and view.vel(id).length() > hp.stage_launch_frac * prm.launch_max_speed):
		st.home[s] = view.pos(id)   # on the ground (a landed stage, a delivery) or hovering out of one: takeoff first
		return AiTag.Tag.LAUNCH
	jobs.release(s, st, kind == OrderSpec.Kind.HAUL and head.haul_mode == OrderSpec.HaulMode.TOW)   # the climb-out (LAUNCH) is over: the low-layer lock is free
	if kind == OrderSpec.Kind.RETURN:
		return modes.think_return(id, s, m, head, view, st, tick)
	if kind == OrderSpec.Kind.HAUL:
		if head.haul_mode == OrderSpec.HaulMode.TOW:
			return jobs.tow(id, s, m, head, view, st, _csink, tick)
		if head.haul_mode == OrderSpec.HaulMode.CAPTURE:
			return jobs.capture(id, s, m, head, view, st, _csink, tick)
		return jobs.ferry_order(id, s, m, head, view, st, _csink, tick)
	if kind == OrderSpec.Kind.MOVE:
		return modes.think_move(id, s, head, view, st)
	if kind == -1:
		return jobs.auto(id, s, m, view, st, _csink, tick)
	return modes.think_patrol(id, s, m, head, kind, view, st, tick)


## The landing law and the ground hold fly the stage modes while a landing or a stay is running (`sub`); LAUNCH is the pad
## climb. The loaded tow's cruise (sub 0) is the common flight with PULL_UP and the shaping.
func _self_flown(m: int, s: int, st: AiState) -> bool:
	return m == AiTag.Tag.RETURN or m == AiTag.Tag.LAUNCH or (_stage_mode(m) and (st.sub[s] == HaulerJobs.S_GO or st.sub[s] == HaulerJobs.S_DOWN))


## The final approach leg (`S_FLY`) is shaped (Separation, the deck floor) but never pulled up: the landing is its aim and the
## sink limit of the shaping keeps the pull-up budget (a Hauler cannot hold 40 m/s at 33 m AGL: PULL_UP would never let it land).
func _no_pull_up(m: int, s: int, st: AiState) -> bool:
	return _self_flown(m, s, st) or (_stage_mode(m) and st.sub[s] == HaulerJobs.S_FLY)


static func _stage_mode(m: int) -> bool:
	return m >= AiTag.Tag.FERRY_PICK and m <= AiTag.Tag.CAPTURE


func _act(id: int, s: int, m: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	if _stage_mode(m) and (st.sub[s] == HaulerJobs.S_GO or st.sub[s] == HaulerJobs.S_DOWN):
		_inp.buttons = 0
		_inp.thrust = 0.0
		_inp.pitch = 0.0
		_inp.yaw = 0.0
		_inp.roll = 0.0
		if st.sub[s] == HaulerJobs.S_GO:
			var _ph: int = modes.landing.act(id, view, st, _inp)   # down on the point: the zero input holds the ship
		return
	super(id, s, m, view, st, sink, tick)


# DOCKED (05 s6.2 / A-119) as the Dart family; on a pad of another team (an open pad it is capturing, R0 B.30 A-147) no
# service comes: it stays for a CAPTURE head and launches at once for anything else.
func _think_docked(id: int, s: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	st.sub[s] = 0   # a docked ship is in no stage
	HaulerLane.drop(st, s)
	var pad: int = view.link(id)
	if pad == 0 or view.team(pad) == view.team(id):
		super(id, s, view, st, sink, tick)
		return
	DockedMode.clear(st, s)   # never the paused-fuel exit here
	var head: OrderSpec = view.order_head(id)
	if head != null and head.kind == OrderSpec.Kind.HAUL and head.haul_mode == OrderSpec.HaulMode.CAPTURE:
		if view.team(head.target) == view.team(id):
			var _c: bool = AiBrain.end_head(id, st, sink)   # captured: the next think is a service stay on its own pad
			_mode(id, s, AiTag.Tag.DOCKED, st, sink, tick)
			return
		if st.hp_mark[s] - view.hp01(id) <= hp.capture_hp_drop:
			_mode(id, s, AiTag.Tag.DOCKED, st, sink, tick)
			return
		var _f: bool = AiBrain.end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)   # under fire: off the pad, evade
	st.home[s] = view.pos(id)
	st.ground_h[s] = st.home[s].length() - Sphere.PLANET_RADIUS
	_mode(id, s, AiTag.Tag.LAUNCH, st, sink, tick)
