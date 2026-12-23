class_name ServerRig extends RefCounted
## Test helper (NET-15): a real ServerSession over one LocalTransport listener with N ClientSessions in one process,
## sharing a LocalClock (nothing sleeps). `step` = one server tick then one client tick each (LOADED once a client is
## LOADING). Every message a client receives on channel 3 is logged as `id | flags << 8` (TEAM_DETAIL flags, KEYFRAME
## scope) so tests can assert the 04 s2.2 / R0 B.19 A-101 order; `send_input` drives a client's INPUT: through its
## Prediction once a POSSESS_ACK made it fly (ships, ground units, towers), else raw with the server's possession epoch.

var world: SimWorld
var content: ContentSet
var session: ServerSession
var clock: LocalClock = LocalClock.new()
var server: LocalTransport
var clients: Array[ClientSession] = []
var endpoints: Array[LocalTransport] = []
var slots: PackedInt32Array = PackedInt32Array()
var senders: Array[InputSender] = []
var ch3: Array[PackedInt32Array] = []       ## per client: channel-3 messages in arrival order
var ch3_tick: Array[PackedInt32Array] = []  ## per client: rig tick of each ch3 entry
var meta_count: Array[PackedInt32Array] = []       ## per client, per roster index: ENTITY_META entries received
var possessed_count: Array[PackedInt32Array] = []  ## per client, per roster index: POSSESSED events received
var load_at: PackedInt32Array = PackedInt32Array()   ## per client: rig step from which LOADING clients send LOADED
var frozen: PackedByteArray = PackedByteArray()      ## per client: 1 = not ticked (a background tab: link up, no traffic)
var _scratch_roster: Roster = Roster.new()
var _scratch_slots: PackedInt32Array = PackedInt32Array()
var _scratch_events: Array[WireEvent] = []
var steps: int = 0


func _init(w: SimWorld, c: ContentSet, ai: AiDriver = null, model: FaultModel = null) -> void:
	world = w
	content = c
	server = LocalTransport.new_server(clock)
	if model != null:
		server.set_fault_model(model)
	session = ServerSession.new(w, c, ai)
	session.add_transport(server)


## A human seat for `slot` / `team` and a ClientSession that connects to it (HELLO on connect).
func add_client(slot: int, team: int, seat: bool = true, hash_bytes: PackedByteArray = PackedByteArray(),
		token: PackedByteArray = PackedByteArray([1, 2, 3])) -> ClientSession:
	if seat:
		session.add_human_seat(slot, team)
	var ep: LocalTransport = server.connect_client()
	var cs: ClientSession = ClientSession.new(ep, slot)
	cs.configure(content, world.terrain())
	var _ok: bool = cs.hello(zero_hash() if hash_bytes.is_empty() else hash_bytes, token, Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER,
			Protocol.Role.PLAYER)
	var k: int = clients.size()
	clients.append(cs)
	endpoints.append(ep)
	var _s: bool = slots.push_back(slot)
	var _l: bool = load_at.push_back(0)
	var _f: bool = frozen.push_back(0)
	senders.append(InputSender.new())
	ch3.append(PackedInt32Array())
	ch3_tick.append(PackedInt32Array())
	var mc: PackedInt32Array = PackedInt32Array()
	var _m: int = mc.resize(Roster.CAPACITY)
	meta_count.append(mc)
	possessed_count.append(mc.duplicate())
	var _c: int = ep.packet.connect(_log.bind(k))
	return cs


func _log(_conn: int, channel: int, bytes: PackedByteArray, k: int) -> void:
	if channel != Protocol.CH_EVENTS or bytes.is_empty():
		return
	var extra: int = 0
	if bytes[0] == Protocol.TEAM_DETAIL and bytes.size() > 5:
		extra = bytes[5]
	elif bytes[0] == Protocol.KEYFRAME and bytes.size() >= KeyframeCodec.HEADER_BYTES:
		extra = KeyframeCodec.scope_of(bytes)
	var _a: bool = ch3[k].push_back(bytes[0] | (extra << 8))
	var _b: bool = ch3_tick[k].push_back(steps)
	_scratch_slots.clear()
	if bytes[0] == Protocol.ENTITY_META and RosterCodec.decode_meta(bytes, _scratch_roster, _scratch_slots) > 0:
		for i: int in _scratch_slots:
			meta_count[k][i] += 1
	elif bytes[0] == Protocol.EVENTS:
		_scratch_events.clear()
		if EventCodec.decode(bytes, _scratch_events) > 0:
			for e: WireEvent in _scratch_events:
				if e.kind == Protocol.EventKind.POSSESSED and e.v[0] >= 0 and e.v[0] < Roster.CAPACITY:
					possessed_count[k][e.v[0]] += 1


## `n` server ticks, each followed by one tick of every client.
func step(n: int = 1) -> void:
	for _i: int in n:
		clock.advance_tick()
		session.tick()
		steps += 1
		for k: int in clients.size():
			var cs: ClientSession = clients[k]
			if frozen[k] != 0:
				continue
			cs.tick()
			if cs.state == ClientSession.State.LOADING and steps >= load_at[k]:
				cs.mark_loaded(cs.welcome.map_hash)


## Client k's pilot input: handed to its Prediction while that flies the unit (INPUT leaves with its next tick), else an
## INPUT for the tick the next server step simulates (`world.tick() + 1`) with the server's current epoch.
func send_input(k: int, input: PilotInput) -> void:
	if clients[k].prediction.flying():
		clients[k].set_pilot_input(input)
		return
	var snd: InputSender = senders[k]
	var e: int = session.epoch_of(slots[k])
	if snd.epoch != e:
		snd.reset(e)
	var _q: PilotInput = snd.push(world.tick() + 1, input)
	endpoints[k].send(LocalTransport.CLIENT_CONN, Protocol.CH_INPUT, snd.build(clients[k].ack_tick()), false)


## Steps until every client is PLAYING (or `max_steps`); returns the steps taken.
func join_all(max_steps: int = 20) -> int:
	for i: int in max_steps:
		var all: bool = true
		for cs: ClientSession in clients:
			all = all and cs.state == ClientSession.State.PLAYING
		if all:
			return i
		step()
	return max_steps


func total_malformed() -> int:
	var n: int = 0
	for cs: ClientSession in clients:
		n += cs.malformed + cs.decoder.malformed + cs.keyframes.malformed
	return n


## Channel-3 ids of client k without the flag byte.
func ch3_ids(k: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for v: int in ch3[k]:
		var _p: bool = out.push_back(v & 0xFF)
	return out


static func zero_hash() -> PackedByteArray:
	var h: PackedByteArray = PackedByteArray()
	var _r: int = h.resize(Protocol.HASH_BYTES)
	return h


## A flight input that holds `alt_m` above the datum (pitch / roll from the server view; test-side autopilot).
static func hold_altitude(view: SimView, id: int, alt_m: float, buttons: int = 0) -> PilotInput:
	var input: PilotInput = PilotInput.new()
	var p: Vector3 = view.pos(id)
	var v: Vector3 = view.vel(id)
	var b: Basis = view.basis(id)
	var n: Vector3 = p.normalized()
	input.thrust = 0.7
	input.pitch = clampf((alt_m - (p.length() - Sphere.PLANET_RADIUS)) * 0.01 - v.dot(n) * 0.05, -1.0, 1.0)
	input.roll = clampf(-b.x.dot(n) * 2.0, -1.0, 1.0)
	input.buttons = buttons
	return input
