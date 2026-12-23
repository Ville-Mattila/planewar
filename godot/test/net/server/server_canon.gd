class_name ServerCanon extends RefCounted
## Test / bench helper (NET-15): the canonical late-game scene of 04 s4.5 behind a real ServerSession. Entity counts:
## 480 units (320 ships + 160 ground), 640 structures, 150 wrecks, PROJECTILES live projectiles topped up between ticks
## (~20 % replicated bombs / rockets, so ~60 at the default 300). World: the perf_tick world (8 players on 8 teams around
## the R0 B.6 start slots, flat datum), whose orbit-and-fire hook runs inside the session's AiDriver (CanonDriver), so the
## AI still runs only inside step(). 8 ClientSessions over LocalTransport (slot k, team k), each with an INTEREST_HINT
## (Tactical camera) on its base cell. The scene itself is CanonicalScene (NET-24).

const SHIPS: int = CanonicalScene.FULL_SHIPS
const GROUND: int = CanonicalScene.FULL_GROUND
const STRUCTURES: int = CanonicalScene.FULL_STRUCTURES
const WRECKS: int = CanonicalScene.FULL_WRECKS
const PROJECTILES: int = CanonicalScene.FULL_PROJECTILES
const CLIENTS: int = 8

var world: PerfTickWorld
var rig: ServerRig


## Builds the scene, joins `clients` clients and sends their hints; false when a client did not join in 40 ticks.
func build(clients: int = CLIENTS, projectiles: int = PROJECTILES) -> bool:
	world = CanonicalScene.full_world(projectiles)
	rig = ServerRig.new(world.world, WorldTestKit.content(), CanonicalScene.driver(world))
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


static func hint(t: int) -> PackedByteArray:
	return CanonicalScene.hint(t)
