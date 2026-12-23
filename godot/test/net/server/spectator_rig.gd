class_name SpectatorRig extends RefCounted
## NET-26 test helper: a ServerRig plus spectator ClientSessions (role SPECTATOR, no seat). Each spectator's every
## received message is logged as (id, channel, the message's tick or -1, the server world tick on arrival).

var rig: ServerRig
var clients: Array[ClientSession] = []
var endpoints: Array[LocalTransport] = []
var got: Array = []                         ## per spectator: Array[PackedInt32Array]


func _init(r: ServerRig) -> void:
	rig = r


func add(token: PackedByteArray = PackedByteArray(), content_hash: PackedByteArray = PackedByteArray()) -> ClientSession:
	var ep: LocalTransport = rig.server.connect_client()
	var cs: ClientSession = ClientSession.new(ep, 0)
	cs.configure(rig.content, rig.world.terrain())
	var _ok: bool = cs.hello(ServerRig.zero_hash() if content_hash.is_empty() else content_hash, token, Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER,
			Protocol.Role.SPECTATOR)
	var log: Array[PackedInt32Array] = []
	got.append(log)
	clients.append(cs)
	endpoints.append(ep)
	var _c: int = ep.packet.connect(func(_conn: int, channel: int, b: PackedByteArray) -> void:
		log.append(PackedInt32Array([b[0], channel, _tick_of(b), rig.world.tick()])))
	return cs


## `n` server ticks; players tick as in ServerRig.step, spectators after them (LOADED as soon as LOADING).
func step(n: int = 1) -> void:
	for _i: int in n:
		rig.step()
		for cs: ClientSession in clients:
			cs.tick()
			if cs.state == ClientSession.State.LOADING:
				cs.mark_loaded(cs.welcome.map_hash)


func peer(k: int = 0) -> ServerPeer:
	var n: int = 0
	for p: ServerPeer in rig.session.peers():
		if p.spectating:
			if n == k:
				return p
			n += 1
	return null


## Ids spectator `k` received.
func ids(k: int = 0) -> Dictionary:
	var out: Dictionary = {}
	for row: PackedInt32Array in got[k]:
		out[row[0]] = int(out.get(row[0], 0)) + 1
	return out


static func _tick_of(b: PackedByteArray) -> int:
	if (b[0] == Protocol.SNAPSHOT or b[0] == Protocol.EVENTS or b[0] == Protocol.TEAM_DETAIL) and b.size() >= 5:
		return b.decode_u32(1)
	return KeyframeCodec.tick_of(b) if b[0] == Protocol.KEYFRAME else -1
