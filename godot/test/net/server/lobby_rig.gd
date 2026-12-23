class_name LobbyRig extends RefCounted
## NET-46 test helper: a ServerSession under a MatchLifecycle with ClientSessions on LocalTransport, the bytes each
## client received, and dropped links that reconnect by their secret.

var content: ContentSet = WorldTestKit.content()
var config: MatchConfig
var rig: ServerRig
var life: MatchLifecycle
var sent: Array[Array] = []          ## per client: [channel, bytes] in arrival order
var online: PackedByteArray = PackedByteArray()      ## per client: 0 = the reconnect connector cannot try

func _init(cfg: MatchConfig, driver: Callable = Callable(), p_content: ContentSet = null) -> void:
	config = cfg
	if p_content != null:
		content = p_content
	var world: SimWorld = config.new_world(content, 7)
	var ai: AiDriver = driver.call(world) if driver.is_valid() else null
	rig = ServerRig.new(world, content, ai)
	life = MatchLifecycle.new(rig.session, content)
	var _ok: bool = life.allocate(config)
	life.lobby.rng.seed = 5

func join(slot: int) -> ClientSession:
	var cs: ClientSession = rig.add_client(slot, config.team_of(slot), false, content.content_hash)
	var k: int = sent.size()
	sent.append([])
	var _o: bool = online.push_back(1)
	_listen(k, rig.endpoints[k])
	cs.reconnect.connectors.append(_connector.bind(k))
	return cs


func _listen(k: int, ep: LocalTransport) -> void:
	var log: Array = sent[k]
	var _c: int = ep.packet.connect(func(_conn: int, ch: int, b: PackedByteArray) -> void: log.append([ch, b]))


func _connector(k: int) -> Transport:
	if online[k] == 0:
		return null
	var ep: LocalTransport = rig.server.connect_client()
	rig.endpoints[k] = ep
	_listen(k, ep)
	return ep


## Client k's link dies on both sides; it cannot try again until `online[k]` is 1.
func drop(k: int) -> void:
	online[k] = 0
	var ep: LocalTransport = rig.endpoints[k]
	var conn: int = ep.server_conn_of()
	ep.sever()
	ep.disconnected.emit(LocalTransport.CLIENT_CONN, Transport.DisconnectReason.TIMEOUT)
	rig.server.close(conn, Transport.DisconnectReason.TIMEOUT)


## Client k gets its connectivity back; steps until it has a WELCOME again. False after `max_steps`.
func come_back(k: int, max_steps: int = 200) -> bool:
	online[k] = 1
	for _i: int in max_steps:
		step()
		if rig.clients[k].state == ClientSession.State.LOADING or rig.clients[k].state == ClientSession.State.PLAYING:
			return true
	return false

func step(n: int = 1) -> void:
	for _i: int in n:
		rig.clock.advance_tick()
		life.tick()
		rig.steps += 1
		for k: int in rig.clients.size():
			var cs: ClientSession = rig.clients[k]
			cs.tick()
			if cs.state == ClientSession.State.LOADING and rig.steps >= rig.load_at[k]:
				cs.mark_loaded(cs.welcome.map_hash)

func until(phase: int, max_steps: int = 900) -> bool:
	for _i: int in max_steps:
		if life.phase == phase:
			return true
		step()
	return life.phase == phase

func doctrine_of(slot: int) -> StringName:
	return rig.session.world().view().player_state(slot).doctrine

func packets(k: int, id: int) -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	for entry: Array in sent[k]:
		var b: PackedByteArray = entry[1]
		if b[0] == id:
			out.append(b)
	return out


# No match_id: the config is a listen host's, so no JoinToken is needed.
static func config_of(humans: PackedInt32Array, mode: StringName = &"pvp_1v1", slots: int = 2) -> MatchConfig:
	var c: MatchConfig = MatchConfig.for_mode(mode, "tiny_test", slots, WorldTestKit.content())
	c.join_window_s = 4.0
	c.countdown_s = 1.0
	for slot: int in humans:
		seat(c, slot)
	return c


static func user(slot: int) -> String:
	return "%08x-0000-4000-8000-000000000000" % (slot + 1)


# A human seat with a unique user_id: NET-28 (#337) adds `player_user_id` and requires one, in either merge order.
static func seat(c: MatchConfig, slot: int, doctrine: int = MatchConfig.DOCTRINE_PICK_IN_LOBBY) -> void:
	c.add_player(slot, c.team_of(slot), doctrine, "p%d" % slot)
	if &"player_user_id" in c:
		var ids: PackedStringArray = c.get(&"player_user_id")
		ids[ids.size() - 1] = user(slot)
		c.set(&"player_user_id", ids)


static func state_of(b: PackedByteArray) -> LobbyState:
	var s: LobbyState = LobbyState.new()
	assert(LobbyState.decode(b, s))
	return s


static func index_of(content: ContentSet, id: StringName) -> int:
	for i: int in content.doctrines.size():
		if content.doctrines[i].id == id:
			return i
	return -1
