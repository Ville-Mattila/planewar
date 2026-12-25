class_name Bug8Kit extends RefCounted
## BUG-8 fixtures: a flat-datum 1v1 on the shipped defs with the shipped driver (`AiSession.make`). Player 0 (human, team 0)
## has its start kit at `C0` plus the finished tech and power every tower def needs; player 1 (team 1) has its kit on the far
## side. Towers come only from a real BUILD command: site, payment, assembly, BUILD_DONE. Nothing here calls
## `AiDriver.register`.

const HZ: int = 30
const C0: Vector3 = Vector3(1, 0, 0)
const FOE: int = 1
const TANK_HP: float = 10000000.0


static func content() -> ContentSet:
	return Ai27Kit.content()


static func def(id: StringName) -> int:
	return content().entity_index[id]


static func block(id: StringName) -> Dictionary:
	for sd: StructureDef in content().structures:
		if sd.id == id:
			return sd.tower
	return {}


static func pool(id: StringName) -> int:
	return roundi(TargetParams.num(block(id), "ammo_pool", 0.0))


static func world(seed_value: int = 8) -> SimWorld:
	var w: SimWorld = SimWorld.new(content())
	var res: Result = w.load_map(MapDef.new(), seed_value, Ai27Kit.rules(&"skirmish", true))
	assert(res.ok, res.message)
	w.add_player(0, 0, &"", PlayerTable.KIND_HUMAN)
	w.add_player(1, FOE, &"", PlayerTable.KIND_HUMAN)
	assert(w.spawn_start_kit(0, C0, DartKit.offset(C0, -900.0, 0.0)), "kit 0")
	assert(w.spawn_start_kit(1, -C0, DartKit.offset(-C0, 900.0, 0.0)), "kit 1")
	for id: StringName in [&"reactor", &"sensor_mast", &"solar_array", &"solar_array"]:
		stamp(w, id)
	w.economy().economy.credit(0, 3000, 1000)
	return w


## The shipped driver; `hook` false: only built (a restore configures it before `SimWorld.deserialize`).
static func driver(w: SimWorld, hook: bool = true) -> AiDriver:
	var d: AiDriver = AiSession.make(content(), w.terrain(), Ai27Kit.MAP, Rng.new(5), PackedInt32Array([0, FOE]))
	assert(d != null, AiSession.last_error)
	if hook:
		w.set_ai_hook(d)
	return d


## A free build cell of player 0 for `id` around `centre` (rings of 60 m).
static func cell(w: SimWorld, id: StringName, centre: Vector3 = C0) -> int:
	for ring: int in range(1, 9):
		for k: int in 12:
			var a: float = TAU * float(k) / 12.0
			var c: int = Sphere.cell_of(DartKit.offset(centre, 60.0 * ring * cos(a), 60.0 * ring * sin(a)), Sphere.GRID_BUILD)
			if w.economy().build.can_place(0, def(id), c, 0) == Build.Reject.OK:
				return c
	return -1


## Scenery, not the subject: a finished structure of player 0.
static func stamp(w: SimWorld, id: StringName) -> void:
	w.economy().economy.credit(0, 3000, 1000)   # can_place checks FUNDS
	w.economy().economy.mark_dirty()
	var c: int = cell(w, id)
	assert(c >= 0, "no cell for %s" % id)
	var _s: int = w.economy().build.stamp(0, def(id), c, 0, true)
	w.economy().economy.mark_dirty()


static func step(w: SimWorld) -> Array[SimEvent]:
	w.step()
	return w.drain_events()


## Player 0 places `id` with a BUILD command; the site id (0: refused).
static func place(w: SimWorld, id: StringName, centre: Vector3 = C0) -> int:
	var before: PackedInt32Array = w.view().structures()
	if w.apply_command(Command.build(0, def(id), cell(w, id, centre), 0)).code != CommandResult.Code.ACCEPTED:
		return 0
	var _e: Array[SimEvent] = step(w)
	for s: int in w.view().structures():
		if not before.has(s):
			return s
	return 0


## Steps until `site`'s BUILD_DONE (that tick included); false after `limit_s`.
static func finish(w: SimWorld, site: int, limit_s: int = 90) -> bool:
	for _k: int in limit_s * HZ:
		for e: SimEvent in step(w):
			if e.kind == SimEvent.Kind.BUILD_DONE and e.a == site:
				return true
	return false


## A tanked enemy Dart of player `owner` (team `FOE`) that hovers `east` m out and `h_rel` m over tower `tw` (see `shoot`).
static func raider(w: SimWorld, tw: int, east: float, h_rel: float, owner: int = 1) -> int:
	var p: Vector3 = Ai17Kit.rel(w, tw, east, 0.0, h_rel)
	var cmd: Command = CommandPayload.debug_spawn(owner, def(&"dart"), owner, FOE, p, Vector3.ZERO, Vector3(0, 1, 0))
	while w.apply_command(cmd).code == CommandResult.Code.REJECTED_RATE:
		var _w: Array[SimEvent] = step(w)
	for e: SimEvent in step(w):
		if e.kind == SimEvent.Kind.SPAWN and e.team == FOE and e.pos.distance_to(p) < 1.0:
			w.store().hp[EntityId.slot(e.a)] = TANK_HP
			return e.a
	return 0


## Destroys entity `id` (DEBUG_SET, HP 0): the DEATH event leaves with this step.
static func destroy(w: SimWorld, id: int) -> void:
	var code: int = w.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0)).code
	assert(code == CommandResult.Code.ACCEPTED, "DEBUG_SET: %d" % code)
	var _e: Array[SimEvent] = step(w)


## A height over the tower inside `id`'s envelope and over its AGL floor.
static func height_in(id: StringName) -> float:
	return TargetParams.num(block(id), "h_rel_min", 0.0) + 150.0 if TargetParams.num(block(id), "h_rel_min", 0.0) > 0.0 else 150.0


## Holds `foe` in place for `ticks`; the HITs of `tw` on it.
static func shoot(w: SimWorld, tw: int, foe: int, ticks: int) -> int:
	var p: Vector3 = w.view().pos(foe)
	var hits: int = 0
	for _k: int in ticks:
		IntelKit.teleport(w, foe, p)
		for e: SimEvent in step(w):
			hits += 1 if e.kind == SimEvent.Kind.HIT and e.a == foe and e.b == tw else 0
	return hits
