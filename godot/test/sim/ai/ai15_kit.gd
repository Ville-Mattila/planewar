class_name Ai15Kit extends RefCounted
## AI-15 fixtures: the SHIPPED defs (ap_hauler carries every block the Hauler brain reads, no fixture autopilots), a flat
## datum SimWorld (players 0 and 2 on team 0, 1 on team 1 = the foe), an AiDriver whose Hauler class runs `HaulerBrain`
## with its overlay, and placement helpers on the sphere: structures and ships by metres of arc along +Y from +X (the
## HarvestTestKit convention), spawned through the applier (no tick passes) and registered with the driver by hand.

const R: float = Sphere.PLANET_RADIUS
const HZ: int = 30
const FOE: int = 1

static var _content: ContentSet = null


static func content() -> ContentSet:
	if _content == null:
		var texts: Dictionary = {}
		for f: String in DirAccess.get_files_at(FlightTestKit.REAL_DEFS_DIR):
			if f.ends_with(".json"):
				texts[f] = FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + f)
		_content = ContentLoader.build(texts, {})
		assert(_content.ok(), "the shipped defs must load: %s" % str(_content.errors))
	return _content


static func ship(id: StringName) -> ShipDef:
	for sd: ShipDef in content().ships:
		if sd.id == id:
			return sd
	return null


static func ap(id: StringName = &"hauler") -> Dictionary:
	return BridgeParams.autopilot_raw(content(), ship(id).autopilot)


static func def_id(id: StringName) -> int:
	return int(content().entity_index.get(id, -1))


## `wreck_life_s` > 0 overrides `economy.wreck_lifetime_s` for this world only (Salvage reads it once, at construction).
static func world(seed_value: int = 7, wreck_life_s: float = 0.0) -> SimWorld:
	var keep: float = content().economy.wreck_lifetime_s
	if wreck_life_s > 0.0:
		content().economy.wreck_lifetime_s = wreck_life_s
	var w: SimWorld = SimWorld.new(content())
	var map: MapDef = MapDef.new()
	var res: Result = w.load_map(map, seed_value, DartKit.rules())
	content().economy.wreck_lifetime_s = keep
	assert(res.ok, res.message)
	w.add_player(0, 0, &"", PlayerTable.KIND_HUMAN)
	w.add_player(FOE, FOE, &"vanguard", PlayerTable.KIND_HUMAN)
	w.add_player(2, 0, &"", PlayerTable.KIND_BOT)
	return w


static func brain(w: SimWorld) -> HaulerBrain:
	var b: HaulerBrain = HaulerBrain.create(content(), ap(), ship(&"hauler"), w.terrain(), FormationKit.ring2_m())
	assert(b != null, "ap_hauler must build the Hauler brain")
	return b


static func cls() -> int:
	return AiClassTable.class_of(AiClassTable.from_content(content()), def_id(&"hauler"))


## AiDriver on `w` with the Hauler brain and overlay on the Hauler class (SPAWN registration by def), hooked.
static func driver(w: SimWorld) -> AiDriver:
	var d: AiDriver = AiDriver.new(Rng.new(3))
	var c: ContentSet = content()
	d.set_class_table(AiClassTable.from_content(c))
	d.set_brain(cls(), brain(w))
	d.set_overlay_params(cls(), OverlayParams.for_ship(ap(), ship(&"hauler"), c.rules, c.rules.tick_hz, c.flight_common))
	d.set_terrain(w.terrain())
	w.set_ai_hook(d)
	return d


static func brain_of(d: AiDriver) -> HaulerBrain:
	return d._brains[cls()]


## Unit direction `east` metres of arc along +Y from +X, `north` metres toward +Z.
static func dir_at(east: float, north: float = 0.0) -> Vector3:
	return Vector3(cos(east / R), sin(east / R), north / R).normalized()


## A point `agl` m above the terrain under `dir`.
static func above(w: SimWorld, dir: Vector3, agl: float) -> Vector3:
	return dir.normalized() * (R + w.terrain().height_at(dir) + agl)


## A finished structure `def` of `owner` on the ground at `east` / `north`; returns its EntityId.
static func put(w: SimWorld, def: StringName, owner: int, east: float, north: float = 0.0) -> int:
	var d: Vector3 = dir_at(east, north)
	var s: int = w._applier.spawn(def_id(def), owner, w._players.team[owner], above(w, d, 0.0), Vector3.ZERO,
			Vector3(-d.y, d.x, 0.0), w.tick())
	assert(s > 0)
	return w.store().id_of(s)


## An Ice Extractor of team 0 on a Cold Trap (`rate` Ice/s) at `east`, its buffer starting at `buffer`.
static func extractor(w: SimWorld, east: float, rate: float, buffer: float, owner: int = 0, north: float = 0.0) -> int:
	var _n: int = w.economy().ice.nodes.add(dir_at(east, north), 100000, rate, 100.0)
	var id: int = put(w, &"ice_extractor", owner, east, north)
	w.store().cargo[EntityId.slot(id)] = buffer
	w.store().cargo_kind[EntityId.slot(id)] = 2
	return id


## A Hauler of `owner` at `p` flying `v`, registered with `d` (`fwd` = its nose).
static func hauler(w: SimWorld, d: AiDriver, owner: int, p: Vector3, v: Vector3, fwd: Vector3) -> int:
	var s: int = w._applier.spawn(def_id(&"hauler"), owner, w._players.team[owner], p, v, fwd, w.tick())
	assert(s > 0)
	var id: int = w.store().id_of(s)
	assert(d.register(id, cls()))
	return id


## Steps `n` ticks, calling `each` (when valid) after every tick with the tick's events; false from `each` stops. Returns the
## number of ticks run.
static func run(w: SimWorld, n: int, each: Callable = Callable()) -> int:
	for k: int in n:
		w.step()
		var ev: Array[SimEvent] = w.drain_events()
		if each.is_valid() and not bool(each.call(ev)):
			return k + 1
	return n


## The dense world of the perf and collision tests: 24 Haulers on AUTO over six Extractors and two Refineries; returns [w, d, ids].
static func crowd(seed_value: int) -> Array:
	var w: SimWorld = world(seed_value)
	var d: AiDriver = driver(w)
	var _r1: int = put(w, &"refinery", 0, 0.0)
	var _r2: int = put(w, &"refinery", 0, -2500.0)
	for k: int in 6:
		var _e: int = extractor(w, 2000.0 + 400.0 * float(k), 8.0, 400.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for i: int in 24:
		var p: Vector3 = above(w, dir_at(300.0 * float(i % 8), 80.0 * float(i / 8)), 150.0)
		var _a: bool = ids.push_back(hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	w._players.team_ice[0] = 0
	return [w, d, ids]


## A wreck of `def` worth `ore` on the ground at `east` / `north`, written into the store; returns its EntityId.
static func wreck(w: SimWorld, def: StringName, ore: float, east: float, north: float = 0.0) -> int:
	var st: EntityStore = w.store()
	var id: int = st.alloc(EntityStore.K_WRECK, w.tick())
	var s: int = EntityId.slot(id)
	var d: Vector3 = dir_at(east, north)
	st.def_id[s] = def_id(def)
	st.pos[s] = above(w, d, 0.0)
	st.up[s] = d
	st.hp[s] = ore
	return id


## A finished neutral structure (no owner, no team: an open relay pad) on the ground at `east` / `north`; its EntityId.
static func put_neutral(w: SimWorld, def: StringName, east: float, north: float = 0.0) -> int:
	var d: Vector3 = dir_at(east, north)
	var s: int = w._applier.spawn(def_id(def), EntityStore.NONE_U8, EntityStore.NONE_U8, above(w, d, 0.0), Vector3.ZERO,
			Vector3(-d.y, d.x, 0.0), w.tick())
	assert(s > 0)
	return w.store().id_of(s)


## A standing HAUL order of `mode` on `target` for `h` (the way a Commander or a possessing player gives it).
static func haul(w: SimWorld, h: int, mode: OrderSpec.HaulMode, target: int) -> void:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HAUL, target)
	spec.haul_mode = mode
	var _r: OrderQueue.Push = w._orders.push(EntityId.slot(h), OrderQueue.STANDING, spec)


## The number of living relay stations `team` holds.
static func relays_of(w: SimWorld, team: int) -> int:
	var n: int = 0
	var v: SimView = w.view()
	for sid: int in v.structures():
		n += 1 if v.def_id(sid) == def_id(&"relay_station") and v.team(sid) == team else 0
	return n
