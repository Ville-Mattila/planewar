class_name CrawlerBrain extends AiBrain
## The Siege Crawler autopilot (05 s6.7, s5.7; AI-18). AUTO = HOLD (01 s4.3): it stands, no BRAKE. MOVE drives to the
## point and stands. ATTACK (mode SIEGE): a firing spot 1,000-1,150 m from the target's last seen position on ground no
## steeper than 10 degrees (its own position when that qualifies, else the ring point nearest its approach), the route
## there (GroundFollower), then traverse in place onto the target's bearing (dead-beat yaw) while the barrel slews to the
## lofted solve (`SiegeAim.loft`, A-74; AI-18b: dead-beat `pitch`, R0 B.31 A-153), and hold FIRE1 (the sim fires per def
## cadence) only on a tick whose slew ends on the solved elevation. An enemy bomb landing within 60 m
## (BOMB_IMPACT through `on_impact`, which the driver turns into a wake) moves it `relocate_step_m` along the ring away
## from the impact (mode RELOCATE), then SIEGE again. The order ends here (AI-59, 05 s3.2): complete when the target died or a
## ground point was under fire for `gun_ticks`; failed with NO_AMMO (05 s6.7), INVALID_TARGET (a unit unseen for
## `ghost_ticks`), UNREACHABLE (no spot, no route) or STUCK; then it holds or takes the next head. A structure or site is shelled at
## its place, seen or not (R0 A-219); a unit is read only while seen: never seen = HOLD, out of sight = not fired at. AiState only: mode,
## `order_tick`, `target`, `home` = target's last seen position, `seen_tick`, `goal` = the spot, `aux_id` = spot search
## index, `bflags`, `fire_mask` (1 = solved), `tti` = the solved elevation, `aim_lead` = own position at the last act,
## `sub` = team + 1, `land_mark` = the last near impact, `timer` = the order's first tick or the last one a pilot drove, `burst_tick` = its first shot since.

const B_ARRIVED: int = 1   ## bflags: the act reached the goal
const B_NOPATH: int = 2    ## bflags: the sim proved the last request has no route
const B_BLAST: int = 4     ## bflags: an enemy bomb landed within relocate_m (set by on_impact, taken by the think)
const B_GAVE_UP: int = 16  ## bflags: no spot for this order: the next think fails it
const B_AIMED: int = 32    ## bflags: the act found the heading on the bearing: hold it without a view read (cleared by every think)
const B_LAID: int = 64     ## bflags: AI-18b: the barrel ends this act's tick on `tti`: hold it without a view read (cleared by every think)
const B_REACHED: int = 128 ## bflags: AI-59: a MOVE came within `arrival_m` of its point (kept until the order ends)

var prm: CrawlerParams
var terrain: Terrain
var stats_thinks: int = 0
var stats_spots: int = 0         ## spot searches
var stats_solves: int = 0        ## lofted solves (SiegeAim.loft calls)
var stats_relocations: int = 0
var stats_no_ammo: int = 0       ## NO_AMMO decisions (05 s6.7)
var stats_gave_up: int = 0
var stats_strikes: int = 0
var _inp: PilotInput = PilotInput.new()
var _ps: ProjectileState = ProjectileState.new()


## The Crawler brain from content (`ap` = the `ap_crawler` dictionary, `t` the map terrain); null when a key is bad.
static func create(c: ContentSet, ap: Dictionary, def: GroundUnitDef, t: Terrain) -> CrawlerBrain:
	var p: CrawlerParams = CrawlerParams.from_content(c, ap, def)
	if p == null or t == null:
		return null
	var b: CrawlerBrain = CrawlerBrain.new()
	b.prm = p
	b.terrain = t
	return b


func think_batch(ids: PackedInt32Array, n: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	for i: int in n:
		think_one(ids[i], view, st, sink, tick)


func act_batch(ids: PackedInt32Array, view: SimView, st: AiState, sink: CommandSink) -> void:
	var tick: int = view.tick()
	for id: int in ids:
		_act(id, EntityId.slot(id), view, st, sink, tick)


func hears_impacts() -> bool:
	return true


## BOMB_IMPACT (the driver, before the tick's thinks): an enemy bomb within `relocate_m` of a sieging Crawler's position
## at its last act marks a relocation; true = wake it.
func on_impact(id: int, ev: SimEvent, st: AiState) -> bool:
	var s: int = EntityId.slot(id)
	var m: int = st.mode[s]
	if (m != AiTag.Tag.SIEGE and m != AiTag.Tag.RELOCATE) or st.sub[s] == 0 or ev.team == st.sub[s] - 1:
		return false
	if ev.pos.distance_to(st.aim_lead[s]) > prm.relocate_m:
		return false
	st.land_mark[s] = ev.pos
	st.bflags[s] |= B_BLAST
	return true


# --- act -------------------------------------------------------------------------------------------------------------

## True for the modes that follow a route until B_ARRIVED.
static func moving(m: int) -> bool:
	return m == AiTag.Tag.SIEGE or m == AiTag.Tag.RELOCATE or m == AiTag.Tag.MOVE


func _act(id: int, s: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	_inp.pitch = 0.0
	_inp.roll = 0.0
	var m: int = st.mode[s]
	var f: int = st.bflags[s]
	if not moving(m):
		GroundFollower.stop(_inp)
	elif (f & (B_AIMED | B_LAID)) == (B_AIMED | B_LAID):
		GroundFollower.stop(_inp)                # on the bearing, barrel laid (fire_mask set: only a think clears either)
		_inp.buttons = PilotInput.FIRE1 if m == AiTag.Tag.SIEGE else 0
	elif (f & B_AIMED) != 0:
		_fire(id, s, m, view, st)                # standing on the bearing: no pose read until the next think
	elif (f & B_ARRIVED) != 0:
		var q: Vector3 = view.pos(id)
		st.aim_lead[s] = q
		_traverse(id, s, q, -view.basis(id).z, m, view, st)
	else:
		var p: Vector3 = view.pos(id)
		st.aim_lead[s] = p
		if GroundFollower.poll(s, st, sink, view) == GroundFollower.Poll.NO_PATH:
			st.bflags[s] |= B_NOPATH
		if GroundFollower.has_route(s, st):
			if GroundFollower.drive(s, p, -view.basis(id).z, tick, st, prm.ground, _inp) == GroundFollower.Drive.ARRIVED:
				st.bflags[s] |= B_ARRIVED
		else:
			GroundFollower.wait(s, tick, st, prm.ground, _inp)
	if not sink.drive(id, _inp):
		GroundFollower.lose_brake(s, st)        # refused: the pilot drives, its BRAKE run is unknown to the AI
		st.timer[s] = float(tick)               # OE2: the clocks of the order start at the release
		st.burst_tick[s] = 0
	elif st.overlay[s] == Overlays.NONE:        # an overlay overrides this drive and books its own
		GroundFollower.book_brake(s, _inp.buttons, st)
		if (_inp.buttons & PilotInput.FIRE1) != 0 and st.burst_tick[s] == 0:
			st.burst_tick[s] = tick


# At the spot: turn in place onto the target's bearing, dead-beat (`yaw` = error / (turn rate x dt), clamped: the tick whose
# turn fits ends exactly on the bearing); within `aim_tol` that last turn is written, B_AIMED set, and it fires this tick
# (step 5 turns before step 9 fires). The barrel slews meanwhile.
func _traverse(id: int, s: int, p: Vector3, fwd: Vector3, m: int, view: SimView, st: AiState) -> void:
	var err: float = SiegeAim.heading_error(p, fwd, st.home[s])
	var yaw: float = clampf(err / (prm.turn_rate * prm.dt), -1.0, 1.0)
	if absf(err) <= prm.aim_tol_rad and absf(yaw) < 1.0:
		st.bflags[s] |= B_AIMED
		_fire(id, s, m, view, st)
		_inp.yaw = yaw
		return
	_inp.thrust = 0.0
	_inp.yaw = yaw
	_inp.buttons = 0
	var _l: bool = _lay(id, s, view, st)


# Stand still on the bearing; FIRE1 while solved (SIEGE only) and the barrel ends this tick on the solved elevation: the
# sim fires at the def cadence.
func _fire(id: int, s: int, m: int, view: SimView, st: AiState) -> void:
	_inp.thrust = 0.0
	_inp.yaw = 0.0
	var laid: bool = _lay(id, s, view, st)
	_inp.buttons = PilotInput.FIRE1 if laid and m == AiTag.Tag.SIEGE else 0


# AI-18b (R0 B.31 A-153): dead-beat barrel slew to `tti` while solved: pitch = clamp((e* - e) / (rate x dt), -1, 1) from
# `SimView.barrel_elevation`; an unclamped pitch lands this tick's step-5 slew on e* exactly (B_LAID: hold, pitch 0, no
# read until the next think). Not solved: hold. True when the barrel ends this tick on e*.
func _lay(id: int, s: int, view: SimView, st: AiState) -> bool:
	if st.fire_mask[s] == 0:
		st.bflags[s] &= ~B_LAID
		return false
	if (st.bflags[s] & B_LAID) != 0:
		return true
	var x: float = (st.tti[s] - view.barrel_elevation(id)) / (prm.barrel_rate * prm.dt)
	_inp.pitch = clampf(x, -1.0, 1.0)
	if absf(x) > 1.0:
		return false
	st.bflags[s] |= B_LAID
	return true


# --- think -----------------------------------------------------------------------------------------------------------

## One think of `id` (rigs, perf).
func think_one(id: int, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	stats_thinks += 1
	var s: int = EntityId.slot(id)
	var p: Vector3 = view.pos(id)
	var team: int = view.team(id)
	st.sub[s] = team + 1
	st.aim_lead[s] = p
	st.bflags[s] &= ~(B_AIMED | B_LAID)          # the act re-checks the bearing and the barrel after every think
	var head: OrderSpec = view.order_head(id)
	var kind: int = head.kind if head != null else -1
	var issued: int = head.issue_tick if head != null else -1
	if issued != st.order_tick[s]:
		st.order_tick[s] = issued
		_reset(s, st, sink)
		st.bflags[s] = 0
		st.seen_tick[s] = 0
		st.burst_tick[s] = 0
		st.timer[s] = float(tick)
		st.mode[s] = AiTag.Tag.NONE
	if kind == OrderSpec.Kind.MOVE:
		_move(id, s, head.point, p, view, st, sink, tick)
	elif kind == OrderSpec.Kind.ATTACK:
		_siege(id, s, head.target, head.point, team, p, view, st, sink, tick)
	else:
		_hold(id, s, st, sink, tick)             # AUTO = HOLD (01 s4.3); HOLD; PATROL / GUARD hold in v1
		if kind == OrderSpec.Kind.GUARD and head.target != 0 and not view.alive(head.target):
			var _g: bool = end_head(id, st, sink, ControlMachine.OrderFail.INVALID_TARGET)   # the guarded structure died


func _mode(id: int, s: int, m: int, st: AiState, sink: CommandSink, tick: int) -> void:
	if st.mode[s] != m:
		sink.set_ai_tag(id, m)
		st.set_mode(id, m, tick)


func _reset(s: int, st: AiState, sink: CommandSink) -> void:
	GroundFollower.clear(s, st, sink)
	st.ground.strikes[s] = 0
	st.bflags[s] &= ~(B_ARRIVED | B_NOPATH | B_BLAST)
	st.aux_id[s] = 0
	st.fire_mask[s] = 0


func _hold(id: int, s: int, st: AiState, sink: CommandSink, tick: int) -> void:
	if st.mode[s] != AiTag.Tag.HOLD:
		_reset(s, st, sink)
	_mode(id, s, AiTag.Tag.HOLD, st, sink, tick)


func _move(id: int, s: int, point: Vector3, p: Vector3, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	if GroundFollower.flat(p, point) <= prm.arrival_m:
		st.bflags[s] |= B_REACHED
	if (st.bflags[s] & B_REACHED) != 0 and end_head(id, st, sink):
		return   # an order is queued behind it; false: a lone MOVE drives on to its point and stands
	if st.mode[s] != AiTag.Tag.MOVE:
		_mode(id, s, AiTag.Tag.MOVE, st, sink, tick)
		_start(s, p, point, st, sink, tick)
	elif (st.bflags[s] & B_ARRIVED) == 0:
		_route_health(id, s, p, view, st, sink, tick)


# Asks for a route to `goal`; the unit waits (BRAKE within the run rule) until it arrives.
func _start(s: int, p: Vector3, goal: Vector3, st: AiState, sink: CommandSink, tick: int) -> void:
	st.bflags[s] &= ~(B_ARRIVED | B_NOPATH)
	st.fire_mask[s] = 0
	var _ok: bool = GroundFollower.request(s, p, goal, prm.mask, st, sink, tick)


# --- siege -----------------------------------------------------------------------------------------------------------

func _siege(id: int, s: int, t: int, point: Vector3, team: int, p: Vector3, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	if st.target[s] != t:
		st.set_target(s, t)
	var seen: bool = t != 0 and view.alive(t) and view.visible_to(team, t)
	var v: int = _verdict(id, s, t, team, seen, view, st, tick)
	if v != AttackHead.OPEN:
		_hold(id, s, st, sink, tick)
		var _e: bool = end_head(id, st, sink, v)
		return
	if t == 0:
		var d: Vector3 = point.normalized()
		st.home[s] = d * (Sphere.PLANET_RADIUS + terrain.height_at(d))
		st.wp[s] = 0
	elif seen or AttackHead.fixed(t, view):     # a structure stands where the order was given, seen or not (R0 A-219)
		var moved: bool = st.seen_tick[s] != 0 and st.home[s].distance_to(view.pos(t)) > prm.loft_tol_m
		st.home[s] = view.pos(t)
		st.seen_tick[s] = tick
		st.wp[s] = 1 if view.def_kind(t) == EntityStore.K_GROUND else 0   # a mover: fired at only while seen
		if moved:
			st.fire_mask[s] = 0                  # re-solve for the new aim point
	elif st.seen_tick[s] == 0:
		_hold(id, s, st, sink, tick)             # never seen under this order: nothing to aim at (vision only)
		return
	if (st.bflags[s] & B_BLAST) != 0:
		_relocate(id, s, p, st, sink, tick)
		return
	var m: int = st.mode[s]
	if m != AiTag.Tag.SIEGE and m != AiTag.Tag.RELOCATE:
		_mode(id, s, AiTag.Tag.SIEGE, st, sink, tick)
		_spot(s, p, p, sink, st, tick)
	elif (st.bflags[s] & B_ARRIVED) == 0:
		_route_health(id, s, p, view, st, sink, tick)
	else:
		_at_spot(id, s, p, seen or st.wp[s] == 0, st, sink, tick)


# Arrived: SIEGE; the spot must still be in the band of the (maybe moved) target and the unit on it; then the solve.
func _at_spot(id: int, s: int, p: Vector3, can_fire: bool, st: AiState, sink: CommandSink, tick: int) -> void:
	_mode(id, s, AiTag.Tag.SIEGE, st, sink, tick)
	if path_left(s, st):
		GroundFollower.clear(s, st, sink)
		st.ground.strikes[s] = 0
	if not prm.in_band(p.distance_to(st.home[s])) or GroundFollower.flat(p, st.goal[s]) > prm.ground.deviate_m:
		_spot(s, p, p, sink, st, tick)           # the target moved or the unit was pushed / driven off
		return
	if not can_fire:
		st.fire_mask[s] = 0                      # a ground unit out of sight is not fired at
		return
	if st.fire_mask[s] == 0:
		stats_solves += 1
		var e: float = SiegeAim.loft(p, st.home[s], prm, terrain, _ps)   # from the sim's muzzle (AI-18b)
		if is_nan(e):
			st.aux_id[s] += 1                    # masked from here: the next ring candidate
			_spot(s, p, st.goal[s], sink, st, tick)
			return
		st.tti[s] = e
		st.fire_mask[s] = 1


static func path_left(s: int, st: AiState) -> bool:
	return GroundFollower.has_route(s, st) or st.path_ticket[s] >= 0


# Is the ATTACK over (AI-59)? `AttackHead.verdict`; a ground point has had `gun_ticks` of fire; no ammo; no spot or route.
func _verdict(id: int, s: int, t: int, team: int, seen: bool, view: SimView, st: AiState, tick: int) -> int:
	var v: int = AttackHead.OPEN
	if t != 0:
		v = AttackHead.verdict(t, team, seen, maxi(st.seen_tick[s], roundi(st.timer[s])), prm.ghost_ticks, view, tick, true)
	elif st.burst_tick[s] != 0 and tick - st.burst_tick[s] >= prm.gun_ticks:
		v = AttackHead.DONE
	if v == AttackHead.OPEN and view.ammo(id) <= 0:
		stats_no_ammo += 1
		return ControlMachine.OrderFail.NO_AMMO
	if v == AttackHead.OPEN and (st.bflags[s] & B_GAVE_UP) != 0:
		return ControlMachine.OrderFail.UNREACHABLE
	return v


# A firing spot for the target at `home`: `p` itself when in the band on flat enough ground and no candidate is being
# skipped, else the first good ring point from the bearing toward `from`, by `aux_id` candidates on; none: HOLD.
func _spot(s: int, p: Vector3, from: Vector3, sink: CommandSink, st: AiState, tick: int) -> void:
	stats_spots += 1
	var t: Vector3 = st.home[s]
	if st.aux_id[s] == 0 and prm.in_band(p.distance_to(t)) and _good(p.normalized(), sink):
		st.goal[s] = p
		GroundFollower.clear(s, st, sink)
		st.bflags[s] |= B_ARRIVED
		st.bflags[s] &= ~B_NOPATH
		st.fire_mask[s] = 0
		return
	var tn: Vector3 = t.normalized()
	var bearing: Vector3 = SiegeAim.bearing_to(t, from)
	var step: float = TAU / float(prm.samples)
	for k: int in range(st.aux_id[s], prm.samples):
		var turn: float = float((k + 1) >> 1) * step * (1.0 if (k & 1) == 0 else -1.0)
		var d: Vector3 = SiegeAim.ring_point(tn, bearing, turn, prm.spot_mid_m)
		if _good(d, sink):
			st.aux_id[s] = k
			_start(s, p, d * (Sphere.PLANET_RADIUS + terrain.height_at(d)), st, sink, tick)
			return
	st.bflags[s] |= B_GAVE_UP                    # no spot: the next think fails the order (UNREACHABLE)
	stats_gave_up += 1


# A spot stands on ground no steeper than `slope_max_deg` and on a path cell that does not block.
func _good(d: Vector3, sink: CommandSink) -> bool:
	if terrain.slope_deg_at_dir(d) > prm.slope_max_deg:
		return false
	var pa: Pathing = sink.pathing()
	return pa == null or not PathGrid.blocks(pa.weight(PathGrid.cell_of(d)))


# A near bomb: `relocate_step_m` along the ring from the current spot, the side away from the impact first, then the
# other side, then two and three steps; none: a fresh ring search.
func _relocate(id: int, s: int, p: Vector3, st: AiState, sink: CommandSink, tick: int) -> void:
	st.bflags[s] &= ~B_BLAST
	stats_relocations += 1
	_mode(id, s, AiTag.Tag.RELOCATE, st, sink, tick)
	var t: Vector3 = st.home[s]
	var tn: Vector3 = t.normalized()
	var bearing: Vector3 = SiegeAim.bearing_to(t, p)
	var away: float = -1.0 if SiegeAim.heading_error(t, bearing, st.land_mark[s]) > 0.0 else 1.0
	var step: float = prm.relocate_step_m / prm.spot_mid_m
	for k: int in prm.relocate_tries:
		var turn: float = away * step * float(1 + (k >> 1)) * (1.0 if (k & 1) == 0 else -1.0)
		var d: Vector3 = SiegeAim.ring_point(tn, bearing, turn, prm.spot_mid_m)
		if _good(d, sink):
			_start(s, p, d * (Sphere.PLANET_RADIUS + terrain.height_at(d)), st, sink, tick)
			return
	st.aux_id[s] = 1
	_spot(s, p, p, sink, st, tick)


# --- route health (05 s5.7, as the Harvester) ------------------------------------------------------------------------

func _route_health(id: int, s: int, p: Vector3, view: SimView, st: AiState, sink: CommandSink, tick: int) -> void:
	var no_path: bool = (st.bflags[s] & B_NOPATH) != 0
	st.bflags[s] &= ~B_NOPATH
	var h: GroundFollower.Health = GroundFollower.health(s, p, tick, no_path, st, view, prm.ground)
	if h == GroundFollower.Health.ASK:
		_start(s, p, st.goal[s], st, sink, tick)
	elif h == GroundFollower.Health.STRIKE:
		_strike(id, s, p, no_path, st, sink, tick)


# Strike 1: repath. Strike 2: the next ring candidate (MOVE: repath). Strike 3: the order fails (05 s5.7), UNREACHABLE without a
# path, else STUCK; only a lone MOVE that came within `arrival_m` stands where it is (it has arrived, OE1).
func _strike(id: int, s: int, p: Vector3, no_path: bool, st: AiState, sink: CommandSink, tick: int) -> void:
	stats_strikes += 1
	var n: int = st.ground.strikes[s] + 1
	st.ground.strikes[s] = n
	var m: int = st.mode[s]
	if n == 1 or (m == AiTag.Tag.MOVE and n == 2):
		_start(s, p, st.goal[s], st, sink, tick)
	elif n == 2:
		st.aux_id[s] += 1
		_spot(s, p, st.goal[s], sink, st, tick)
	elif m == AiTag.Tag.MOVE and (st.bflags[s] & B_REACHED) != 0:
		GroundFollower.clear(s, st, sink)
		st.bflags[s] |= B_ARRIVED
	else:
		stats_gave_up += 1
		_hold(id, s, st, sink, tick)
		var _e: bool = end_head(id, st, sink, ControlMachine.OrderFail.UNREACHABLE if no_path else ControlMachine.OrderFail.STUCK)
