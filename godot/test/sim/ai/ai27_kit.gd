class_name Ai27Kit extends RefCounted
## AI-27 fixtures: an N-bot match on cradle built the shipped way (`AiSession.make` on the shipped defs, `Ai16Kit`),
## one bot per slot in `slots` (team = index in `slots`, so FFA by default), each with the R0 B.6 start kit, the start
## units registered, every slot scheduled at `tier`; the mode's rules give the match arc (05 s7.6: sieges from EXPAND).

const HZ: int = 30
const MAP: String = "res://content/maps/cradle"
const MAPS: String = "res://content/maps/"


static func content() -> ContentSet:
	return Ai16Kit.content()


## The mode's rules; `debug`: DEBUG_SPAWN allowed (scripted scenarios).
static func rules(mode_id: StringName, debug: bool = false) -> MatchRules:
	var c: ContentSet = content()
	var md: ModeDef = null
	for m: ModeDef in c.modes:
		if m.id == mode_id:
			md = m
	var r: MatchRules = MatchRules.from_defs(md, c.match_rules, c.rules, &"")
	r.debug_commands = debug
	return r


## A cradle world with bots on `slots` (team k for slots[k] unless `teams` names them), start kits, Ice nodes marked.
static func world(seed_value: int, slots: PackedInt32Array, doctrines: Array[StringName], mode_id: StringName = &"skirmish",
		teams: PackedInt32Array = PackedInt32Array(), debug: bool = false, caps_units: int = 0) -> SimWorld:
	var w: SimWorld = SimWorld.new(content())
	var map: MapDef = MapDef.new()
	map.id = &"cradle"
	var mr: MatchRules = rules(mode_id, debug)
	if caps_units > 0:                    # AI-26: a unit cap of its own (a copy: the shipped profile stays)
		var cp: CapsDef = CapsDef.new()
		cp.units = caps_units
		cp.structures = mr.caps.structures
		cp.projectiles = mr.caps.projectiles
		cp.wrecks = mr.caps.wrecks
		cp.slots = mr.caps.slots
		mr.caps = cp
	var res: Result = w.load_map(map, seed_value, mr)
	assert(res.ok, res.message)
	for k: int in slots.size():
		var tm: int = teams[k] if k < teams.size() else k
		w.add_player(slots[k], tm, doctrines[k % doctrines.size()], PlayerTable.KIND_BOT)
	var _fields: int = w.economy().harvest.fields.load_map_dir(MAP)
	var _traps: int = w.economy().ice.nodes.load_map_dir(MAP)
	var f: Dictionary = Ai23Kit.features(&"cradle")
	for slot: int in slots:
		var dir: Vector3 = _vec(((f["start_slots"] as Array)[slot] as Dictionary)["dir"])
		var toward: Vector3 = Vector3.ZERO
		for n: Variant in f["nodes"]:
			var nd: Dictionary = n
			if nd["kind"] == "ore_field" and int(nd["slot"]) == slot and toward == Vector3.ZERO:
				toward = _vec(nd["dir"])
		assert(w.spawn_start_kit(slot, dir, toward), "start kit of slot %d" % slot)
	for n: Variant in f["nodes"]:
		var nd: Dictionary = n
		if nd["kind"] == "cold_trap":
			w.economy().build.grid.mark_node(Sphere.cell_of(_vec(nd["dir"]), Sphere.GRID_BUILD), true)
	return w


static func _vec(a: Variant) -> Vector3:
	var l: Array = a
	return Vector3(float(l[0]), float(l[1]), float(l[2])).normalized()


## The shipped driver (`AiSession.make`) hooked on `w`, tracking `n_teams` teams, start units registered, `slots` scheduled.
static func driver(w: SimWorld, slots: PackedInt32Array, n_teams: int, tier: int = 2, rng_seed: int = 5) -> AiDriver:
	var teams: PackedInt32Array = PackedInt32Array()
	for t: int in n_teams:
		var _a: bool = teams.push_back(t)
	var d: AiDriver = AiSession.make(content(), w.terrain(), MAP, Rng.new(rng_seed), teams)
	assert(d != null, AiSession.last_error)
	w.set_ai_hook(d)
	var table: PackedByteArray = AiClassTable.from_content(content())
	for s: int in w.store().ground:
		var cls: int = AiClassTable.class_of(table, w.store().def_id[s])
		if cls != AiClassTable.NONE:
			var _r: bool = d.register(w.store().id_of(s), cls)
	for s: int in slots:
		d.schedule_bot(s, tier)
	return d


static func commander(d: AiDriver) -> CommanderBrain:
	return d._brains[AiSession.BOT_CLASS] as CommanderBrain


static func military(d: AiDriver) -> MilitaryManager:
	return commander(d).military


## Steps `n` ticks, draining events; counts cross-team HIT events into the return value.
static func run(w: SimWorld, n: int) -> int:
	var hits: int = 0
	for _k: int in n:
		w.step()
		for e: SimEvent in w.drain_events():
			if e.kind == SimEvent.Kind.HIT and w.view().team(e.a) != w.view().team(e.b):
				hits += 1
	return hits
