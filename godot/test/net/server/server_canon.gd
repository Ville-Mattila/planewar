class_name ServerCanon extends RefCounted
## Test / bench helper (NET-15): the canonical late-game scene of 04 s4.5 behind a real ServerSession. Entity counts:
## 480 units (320 ships + 160 ground), 640 structures, 150 wrecks, PROJECTILES live projectiles topped up between ticks
## (~20 % replicated bombs / rockets, so ~60 at the default 300). World: the perf_tick world (8 players on 8 teams around
## the R0 B.6 start slots, flat datum), whose orbit-and-fire hook runs inside the session's AiDriver (CanonDriver), so the
## AI still runs only inside step(). 8 ClientSessions over LocalTransport (slot k, team k), each with an INTEREST_HINT
## (Tactical camera) on its base cell. NET-24 owns the nightly canonical fixture; this is the in-process one.

const SHIPS: int = 320
const GROUND: int = 160
const STRUCTURES: int = 640
const WRECKS: int = 150
const PROJECTILES: int = 300
const CLIENTS: int = 8

var world: PerfTickWorld
var rig: ServerRig


class CanonDriver extends AiDriver:
	var orbit: SimAiHook = null

	func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void:
		orbit.on_tick(tick, view, sink)
		super.on_tick(tick, view, sink)


## Builds the scene, joins `clients` clients and sends their hints; false when a client did not join in 40 ticks.
func build(clients: int = CLIENTS) -> bool:
	world = PerfTickWorld.new(SHIPS, GROUND, STRUCTURES, WRECKS, PROJECTILES, &"")
	var driver: CanonDriver = CanonDriver.new()
	driver.orbit = _orbit(world)
	rig = ServerRig.new(world.world, WorldTestKit.content(), driver)
	for k: int in clients:
		var _c: ClientSession = rig.add_client(k, k)
	var joined: bool = rig.join_all(40) < 40
	for k: int in clients:
		rig.endpoints[k].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, hint(k), true)
	return joined


## One server + client tick with the projectile top-up before it (untimed, as in perf_tick).
func step(n: int = 1) -> void:
	for _i: int in n:
		world.top_up()
		rig.step()


## Bytes every peer was sent since its join, per peer.
func bytes_per_peer() -> PackedInt64Array:
	var out: PackedInt64Array = PackedInt64Array()
	for p: ServerPeer in rig.session.peers():
		var n: int = 0
		for b: int in p.bytes_out:
			n += b
		var _a: bool = out.push_back(n)
	return out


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


static func _orbit(pw: PerfTickWorld) -> SimAiHook:
	var h: PerfTickWorld.OrbitHook = PerfTickWorld.OrbitHook.new()
	h.ships = pw.ships
	h.fire = pw.fire
	h.towers = pw.towers
	h.path_load = pw.path_load
	for t: int in PerfTickWorld.TEAMS:
		h.bases.push_back(base_dir(t))
	return h
