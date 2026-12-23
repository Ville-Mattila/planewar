class_name ReconnectRig extends RefCounted
## NET-20 test helper: a ServerRig whose clients reconnect over fresh LocalTransport endpoints. `online` is the client
## side's connectivity (false: the connector cannot try); `sever` kills a client's link without telling the server,
## `cut` also closes the server's side (its transport timeout). Every message each client receives is logged by id with
## its arrival step, and the takeover hook is recorded.

var rig: ServerRig
var online: PackedByteArray = PackedByteArray()
var log: Array[PackedInt32Array] = []
var log_step: Array[PackedInt32Array] = []
var takeovers: Array[Vector2i] = []        ## (slot, at_once)
var connects: PackedInt32Array = PackedInt32Array()   ## per client: endpoints made by the connector


func _init(w: SimWorld, model: FaultModel = null) -> void:
	rig = ServerRig.new(w, WorldTestKit.content(), null, model)
	rig.session.reconnect.on_takeover = func(slot: int, at_once: bool) -> void: takeovers.append(Vector2i(slot, int(at_once)))


func add_client(slot: int, team: int, token: PackedByteArray = PackedByteArray([1, 2, 3])) -> ClientSession:
	var k: int = rig.clients.size()
	var cs: ClientSession = rig.add_client(slot, team, true, PackedByteArray(), token)
	var _o: bool = online.push_back(1)
	var _c: bool = connects.push_back(0)
	log.append(PackedInt32Array())
	log_step.append(PackedInt32Array())
	_listen(k, rig.endpoints[k])
	cs.reconnect.connectors.append(connector.bind(k))
	return cs


func connector(k: int) -> Transport:
	if online[k] == 0:
		return null
	var ep: LocalTransport = rig.server.connect_client()
	rig.endpoints[k] = ep
	connects[k] += 1
	_listen(k, ep)
	return ep


func _listen(k: int, ep: LocalTransport) -> void:
	var _a: int = ep.packet.connect(func(_conn: int, _channel: int, bytes: PackedByteArray) -> void:
		var _p: bool = log[k].push_back(bytes[0])
		var _q: bool = log_step[k].push_back(rig.steps))


func clear_log(k: int) -> void:
	log[k].clear()
	log_step[k].clear()


## The client's side of the link dies; the server keeps its side.
func sever(k: int) -> void:
	var ep: LocalTransport = rig.endpoints[k]
	ep.sever()
	ep.disconnected.emit(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.TIMEOUT)


## Both sides drop (the server's timeout fired).
func cut(k: int) -> void:
	var conn: int = rig.endpoints[k].server_conn_of()
	sever(k)
	rig.server.close(conn, Transport.DisconnectReason.TIMEOUT)


## Cuts client k's side right after the server built the next WELCOME for `slot`, before the client reads it (the
## server keeps its link). False when no WELCOME was built within `max_steps`.
func lose_next_welcome(k: int, slot: int, max_steps: int = 200) -> bool:
	var before: PackedByteArray = rig.session.reconnect.secret_of(slot).duplicate()
	for _i: int in max_steps:
		rig.frozen[k] = 1
		rig.step()
		if rig.session.reconnect.secret_of(slot) != before:
			sever(k)
			rig.frozen[k] = 0
			return true
		rig.frozen[k] = 0
		rig.clients[k].tick()
	return false


## Steps until client k is PLAYING; returns the steps taken (or `max_steps`).
func until_playing(k: int, max_steps: int) -> int:
	for i: int in max_steps:
		if rig.clients[k].state == ClientSession.State.PLAYING:
			return i
		rig.step()
	return max_steps


func step(n: int = 1) -> void:
	rig.step(n)


func step_to(at: int) -> void:
	rig.step(at - rig.steps)


func status_of(k: int, slot: int) -> int:
	return rig.clients[k].view().players.status[slot]


## The client's roster indices equal what the server says it holds, and nothing is waiting for meta.
func roster_complete(k: int) -> bool:
	var p: ServerPeer = rig.session.peer_of_slot(rig.slots[k])
	if p == null or rig.clients[k].roster_sync.held_count() != 0:
		return false
	for i: int in Roster.CAPACITY:
		if p.roster.has(i) != rig.clients[k].roster_sync.roster.has(i):
			return false
	return true


## A HELLO from a fresh endpoint with the given credentials; returns the client after `steps_n` steps.
func hello_as(session_id: int, secret: PackedByteArray, token: PackedByteArray = PackedByteArray(),
		steps_n: int = 8) -> ClientSession:
	var ep: LocalTransport = rig.server.connect_client()
	var cs: ClientSession = ClientSession.new(ep, 0)
	cs.configure(rig.content, rig.world.terrain())
	cs.set_credentials(session_id, secret)
	var _ok: bool = cs.hello(ServerRig.zero_hash(), token, Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER,
			Protocol.Role.PLAYER)
	for _i: int in steps_n:
		rig.clock.advance_tick()
		rig.session.tick()
		cs.tick()
	return cs
