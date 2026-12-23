class_name CanonicalScene extends RefCounted
## The net canonical scene builder (NET-24; 04 s4.5, s15.2): the perf_tick world (8 players on 8 teams around the
## R0 B.6 start slots, flat datum) at chosen entity counts, with its orbit-and-fire hook inside the session's AiDriver
## (so the AI runs only inside SimWorld.step) and the INTEREST_HINT a client sends for its team's base.
## ServerCanon (in-process, NET-15) and DualListenerRig (real sockets) both build from here.

## 04 s4.5: 480 units, 640 structures, 150 wrecks; projectiles are topped up between ticks.
const FULL_SHIPS: int = 320
const FULL_GROUND: int = 160
const FULL_STRUCTURES: int = 640
const FULL_WRECKS: int = 150
const FULL_PROJECTILES: int = 300
## dual_listener_test's 400 entities (04 s15.2), in the S-NET-1 shape of 04 s15.3: 300 ships, 100 structures.
const DUAL_SHIPS: int = 300
const DUAL_GROUND: int = 0
const DUAL_STRUCTURES: int = 100
const DUAL_WRECKS: int = 0
const DUAL_PROJECTILES: int = 60


class Driver extends AiDriver:
	var orbit: SimAiHook = null

	func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void:
		orbit.on_tick(tick, view, sink)
		super.on_tick(tick, view, sink)


static func full_world(projectiles: int = FULL_PROJECTILES) -> PerfTickWorld:
	return PerfTickWorld.new(FULL_SHIPS, FULL_GROUND, FULL_STRUCTURES, FULL_WRECKS, projectiles, &"")


static func dual_world() -> PerfTickWorld:
	return PerfTickWorld.new(DUAL_SHIPS, DUAL_GROUND, DUAL_STRUCTURES, DUAL_WRECKS, DUAL_PROJECTILES, &"")


## The AiDriver to give ServerSession: it runs the world's orbit hook.
static func driver(pw: PerfTickWorld) -> Driver:
	var h: PerfTickWorld.OrbitHook = PerfTickWorld.OrbitHook.new()
	h.ships = pw.ships
	h.fire = pw.fire
	h.towers = pw.towers
	h.path_load = pw.path_load
	for t: int in PerfTickWorld.TEAMS:
		h.bases.push_back(base_dir(t))
	var d: Driver = Driver.new()
	d.orbit = h
	return d


static func base_dir(t: int) -> Vector3:
	return Sphere.from_lat_lon(0.0, deg_to_rad(Sphere.SLOT_LON0_DEG + Sphere.SLOT_SPACING_DEG * t), 1.0)


## INTEREST_HINT (0x09): Tactical camera on team t's base cell, altitude 400 m, radius 600 m.
static func hint(t: int) -> PackedByteArray:
	var cell: int = Codec.pos_cell(Codec.quantize_pos(base_dir(t) * (Sphere.PLANET_RADIUS + 10.0)))
	var b: PackedByteArray = PackedByteArray([Protocol.INTEREST_HINT, InterestClient.CameraTier.TACTICAL, 0, 0, 0, 0, 0, 0])
	b.encode_u16(2, cell)
	b.encode_u16(4, 400)
	b.encode_u16(6, 600)
	return b
