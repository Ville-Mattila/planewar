class_name OrbitKit extends RefCounted
## AI-53 rig: one ship flying an orbit order (MOVE arrival, HOLD, GUARD) on the flat datum through SimWorld.step() with
## an AiDriver hook running the class brain of `content` (the shipped defs, `Ai16Kit.content()`, or a fixture set such
## as `Ai14Kit.content()`), its overlays and SPAWN registration. `measure` reports the horizontal (tangent-plane)
## distance of the ship from the orbit centre over a window after a settle: min / mean / max and the mean |error|.

const R: float = Sphere.PLANET_RADIUS
const HZ: int = 30


class Stats extends RefCounted:
	var lo: float = INF
	var hi: float = 0.0
	var mean: float = 0.0
	var mean_err: float = 0.0          ## mean |d - radius| over the window
	var agl_lo: float = INF
	var agl_hi: float = 0.0
	var v_lo: float = INF              ## AI-56: speed (|vel|) min / max over the window
	var v_hi: float = 0.0
	var vr_lo: float = INF             ## AI-56: radial (vertical) speed min over the window; < 0 = sinking
	var n: int = 0
	var left_order: bool = false       ## the head order changed (RTB) or the ship died during the run
	var tags: Dictionary = {}

	func text(what: String, radius: float) -> String:
		return "%s: R %.0f, horizontal %.1f / %.1f / %.1f m (min / mean / max), mean |err| %.1f m, AGL %.1f-%.1f, speed %.1f-%.1f, vr min %.2f, n %d, left %s, tags %s" % [
			what, radius, lo, mean, hi, mean_err, agl_lo, agl_hi, v_lo, v_hi, vr_lo, n, str(left_order), str(tags.keys())]


static func ship(c: ContentSet, id: StringName) -> ShipDef:
	for sd: ShipDef in c.ships:
		if sd.id == id:
			return sd
	return null


static func def_id(c: ContentSet, id: StringName) -> int:
	return int(c.entity_index.get(id, -1))


## The class brain of ship `id` on `c` (null on a missing key).
static func brain(c: ContentSet, id: StringName, t: Terrain) -> DartBrain:
	var sd: ShipDef = ship(c, id)
	var ap: Dictionary = BridgeParams.autopilot_raw(c, sd.autopilot)
	var r2: float = FormationKit.ring2_m()
	if id == &"lancer":
		return LancerBrain.create(c, ap, sd, t, r2)
	if id == &"bomber":
		return BomberBrain.create(c, ap, sd, t, r2)
	if id == &"scout":
		return ScoutBrain.create(c, ap, sd, t, r2)
	return DartBrain.from_content(c, ap, sd, t, r2)


## A flat-datum world on `c` (players 0 and 2 on team 0, 1 on team 1) whose hook runs the brain of `id`.
static func world(c: ContentSet, id: StringName, seed_value: int = 53) -> SimWorld:
	return world_on(c, id, AiDriver.new(Rng.new(3)), seed_value)


## AI-56: `world` with the caller's driver `d` (to read its AiState, e.g. the `home` a no-pad LOITER orbits).
static func world_on(c: ContentSet, id: StringName, d: AiDriver, seed_value: int = 53) -> SimWorld:
	var w: SimWorld = SimWorld.new(c)
	var res: Result = w.load_map(MapDef.new(), seed_value, DartKit.rules())
	assert(res.ok, res.message)
	w.add_player(0, 0, &"", PlayerTable.KIND_HUMAN)
	w.add_player(1, DartKit.FOE, &"vanguard", PlayerTable.KIND_HUMAN)
	w.add_player(2, 0, &"", PlayerTable.KIND_BOT)
	var table: PackedByteArray = AiClassTable.from_content(c)
	var cls: int = AiClassTable.class_of(table, def_id(c, id))
	d.set_class_table(table)
	var b: DartBrain = brain(c, id, w.terrain())
	assert(b != null, "%s brain must build" % id)
	d.set_brain(cls, b)
	var sd: ShipDef = ship(c, id)
	d.set_overlay_params(cls, OverlayParams.for_ship(BridgeParams.autopilot_raw(c, sd.autopilot), sd, c.rules, c.rules.tick_hz,
		c.flight_common))
	d.set_terrain(w.terrain())
	w.set_ai_hook(d)
	return w


## Spawns `id` (team 0) at `p` flying along the unit tangent `h` at its cruise speed; returns the id.
static func spawn_at(w: SimWorld, c: ContentSet, id: StringName, p: Vector3, h: Vector3) -> int:
	var cmd: Command = CommandPayload.debug_spawn(0, def_id(c, id), 0, 0, p, h * ship(c, id).v_cruise, h)
	var code: int = w.apply_command(cmd).code
	assert(code == CommandResult.Code.ACCEPTED, "spawn %s: %d" % [id, code])
	w.step()
	var out: int = 0
	for e: SimEvent in w.drain_events():
		if e.kind == SimEvent.Kind.SPAWN:
			out = e.a
	return out


## Spawns `id` `off_m` east of the unit direction `at`, `agl` m up, flying north.
static func spawn(w: SimWorld, c: ContentSet, id: StringName, at: Vector3, off_m: float, agl: float) -> int:
	var dir: Vector3 = DartKit.offset(at, off_m, 0.0)
	return spawn_at(w, c, id, DartKit.above(w, dir, agl), Sphere.tangent_frame(dir).y)


## Orders `spec` for `id` (player 0) and steps once so the head is set.
static func order(w: SimWorld, id: int, spec: OrderSpec) -> void:
	var res: CommandResult = w.apply_command(Command.order(0, PackedInt32Array([id]), spec))
	assert(res.code == CommandResult.Code.ACCEPTED, "order %d refused: %d" % [spec.kind, res.code])
	w.step()
	var _e: Array[SimEvent] = w.drain_events()


## Horizontal distance of `p` from the centre `c` in p's tangent plane (the orbit law's own measure).
static func horizontal(p: Vector3, c: Vector3) -> float:
	var up: Vector3 = p.normalized()
	var r: Vector3 = p - c
	return (r - up * r.dot(up)).length()


## Steps `settle_s` then measures `window_s` of the ship's horizontal distance from `centre` against `radius`.
static func measure(w: SimWorld, id: int, centre: Vector3, radius: float, settle_s: int, window_s: int) -> Stats:
	var st: Stats = Stats.new()
	var v: SimView = w.view()
	var head0: OrderSpec = v.order_head(id)
	var issue: int = head0.issue_tick if head0 != null else -1
	var sum: float = 0.0
	var err: float = 0.0
	for k: int in (settle_s + window_s) * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		if not v.alive(id):
			st.left_order = true
			break
		var h: OrderSpec = v.order_head(id)
		st.left_order = st.left_order or (h.issue_tick if h != null else -1) != issue
		if k < settle_s * HZ:
			continue
		var p: Vector3 = v.pos(id)
		var d: float = horizontal(p, centre)
		var agl: float = p.length() - R - w.terrain().height_at(p)
		st.lo = minf(st.lo, d)
		st.hi = maxf(st.hi, d)
		st.agl_lo = minf(st.agl_lo, agl)
		st.agl_hi = maxf(st.agl_hi, agl)
		var vel: Vector3 = v.vel(id)
		st.v_lo = minf(st.v_lo, vel.length())
		st.v_hi = maxf(st.v_hi, vel.length())
		st.vr_lo = minf(st.vr_lo, vel.dot(p.normalized()))
		sum += d
		err += absf(d - radius)
		st.n += 1
		st.tags[v.ai_tag(id)] = true
	if st.n > 0:
		st.mean = sum / float(st.n)
		st.mean_err = err / float(st.n)
	return st
