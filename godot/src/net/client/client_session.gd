class_name ClientSession extends RefCounted
## The client half of the match plane (01 s9.4, 04 s2.2, s5): one per match, on any Transport (LocalTransport,
## ENet, WebSocket, ReplayTransport). State machine CONNECTING -> LOADING (WELCOME) -> PLAYING (LOADED sent
## and a world state decoded: the join KEYFRAME or a FULL snapshot) -> ENDED (MATCH_END, REFUSE, `leave`); a transport loss in LOADING / PLAYING is RECONNECTING
## (ClientReconnect retries, NET-20; a new WELCOME resets the world). `tick()` (30 Hz, single-threaded, web-safe) polls the transport, routes every packet
## through the total decoders (ClientRoute; catalogue channel check first, 04 s11.4: a wrong-channel, unknown or oversize message
## is dropped and counted), advances the clock (ClientClock: drift estimator, time dilation), sends SNAPSHOT_ACK for
## complete ticks only (10 Hz, R0 B.10 A-36), PING (1 Hz) and RosterSync's REQUEST_KEYFRAME, then samples
## NetSimView at the render tick, then runs `prediction` (NET-18: reconcile, predict to the input tick, INPUT on
## channel 1; POSSESS_ACK / RELEASED / COMMAND_RESULT and the DEATH / LAUNCHED / TETHERED events drive its state machine).

enum State { CONNECTING, LOADING, PLAYING, RECONNECTING, ENDED }

signal state_changed(state: int)

const ACK_EVERY_TICKS: int = 3              ## SNAPSHOT_ACK 10/s when not possessing (04 s2.3)
const PING_EVERY_TICKS: int = 30            ## PING 1/s
const HINT_EVERY_MS: float = 200.0          ## INTEREST_HINT at most 5/s (04 s2.3)

var state: int = State.CONNECTING
var local_player: int = 0
var team: int = 0
var phase: int = Protocol.SessionPhase.LOBBY
var welcome: WelcomeInfo = WelcomeInfo.new()
var clock: ClientClock = ClientClock.new()
var roster_sync: RosterSync = RosterSync.new()
var decoder: SnapshotDecoder
var keyframes: KeyframeCodec = KeyframeCodec.new()
var refuse_reason: int = -1
var end_reason: int = -1
var events: Array[WireEvent] = []           ## decoded this tick (cleared at the start of tick())
var lobby: ClientLobby = ClientLobby.new()  ## the doctrine pick (NET-46)
var command_results: Array[Vector3i] = []   ## this tick's COMMAND_RESULTs: (seq, Protocol.ResultCode, detail)
var match_result: MatchEndInfo = null       ## MATCH_END: winner, reason, rows (null until then)
var pilot_input: PilotInput = null          ## the latest local input (Prediction, NET-18)
var prediction: Prediction                  ## the possessed unit's prediction (NET-18, net/predict)
var predict_us: int = 0                     ## time of the last Prediction.update (the 03 s10.2 row's prediction share)
var ticks: int = 0
var last_tick_us: int = 0
## counters
var packets_in: int = 0
var dropped: int = 0                        ## wrong channel, unknown / reserved id, oversize, wrong state
var malformed: int = 0                      ## a decoder rejected the bytes
var snapshots_ok: int = 0
var held: int = 0
var keyframes_applied: int = 0
var acks_sent: int = 0
var last_ack: int = 0
var _transport: Transport
var _server_conn: int = 1                          # the server's conn id on this endpoint (LocalTransport.CLIENT_CONN)
var _view: NetSimView
var reconnect: ClientReconnect = ClientReconnect.new()
var _hello: Array = []                             # hello() arguments, re-encoded with the credentials per connection
var _map_hash: PackedByteArray = PackedByteArray()
var _loaded: bool = false
var _cmd_seq: int = 0
var _router: ClientRoute = ClientRoute.new()
var _clock_src: LocalClock = null
var _clock_tick: int = 0                    # newest snapshot tick fed to the clock
var _clock_new: int = 0                     # newest snapshot tick received: one clock sample per poll
var _fresh: bool = false                    # set_pilot_input since the last tick
var _hint: PackedByteArray = PackedByteArray()        # the latest INTEREST_HINT
var _hint_sent: PackedByteArray = PackedByteArray()   # what this connection's server has
var _hint_ms: float = -HINT_EVERY_MS


func _init(transport: Transport, player: int) -> void:
	_transport = transport
	local_player = player
	decoder = SnapshotDecoder.new(0.0, 30, 0, roster_sync.roster)
	_view = NetSimView.new(roster_sync.roster, decoder)
	_view.slot_id = player
	prediction = Prediction.new(_view, decoder)
	_wire(transport)


func _wire(transport: Transport) -> void:
	if transport is LocalTransport:
		_clock_src = (transport as LocalTransport).clock
	var _a: int = transport.connected.connect(_on_connected)
	var _b: int = transport.disconnected.connect(_on_disconnected)
	var _c: int = transport.packet.connect(_on_packet)


## Swaps the transport (a reconnect attempt, NET-20): the old one's signals are dropped and it is closed.
func attach(transport: Transport) -> void:
	_transport.connected.disconnect(_on_connected)
	_transport.disconnected.disconnect(_on_disconnected)
	_transport.packet.disconnect(_on_packet)
	_transport.close(_server_conn, Transport.DisconnectReason.LOCAL_CLOSE)
	_transport = transport
	_server_conn = 1
	_wire(transport)


## A restarted client's stored WELCOME credentials (04 s5.7); sent with the next HELLO.
func set_credentials(session_id: int, secret: PackedByteArray) -> void:
	welcome.session_id = session_id
	welcome.secret = secret


## Content defs (gravity, tick rate, radii) and the loaded map's terrain.
func configure(content: ContentSet, terrain: Terrain) -> void:
	configure_defs(NetDefs.new(content), terrain)
	prediction.configure(content, terrain)


## configure with prepared tables (tests, replays with a recorded content set).
func configure_defs(defs: NetDefs, terrain: Terrain) -> void:
	_view.bind(defs, terrain)
	clock = ClientClock.new(defs.tick_hz)


## HELLO to send on connect (or now, when the transport is already connected). Empty bytes on bad arguments.
func hello(content_hash: PackedByteArray, join_token: PackedByteArray, platform: int, input_class: int, role: int) -> bool:
	_hello = [content_hash, join_token, platform, input_class, role]
	return not _hello_bytes().is_empty()


func _hello_bytes() -> PackedByteArray:
	if _hello.is_empty():
		return PackedByteArray()
	var content_hash: PackedByteArray = _hello[0]
	var token: PackedByteArray = _hello[1]
	var platform: int = _hello[2]
	var input_class: int = _hello[3]
	var role: int = _hello[4]
	return SessionCodec.encode_hello(content_hash, token, 0, platform, input_class, role, welcome.session_id, welcome.secret)


## The app's own call, once the map is loaded and verified and its view is warm: LOADED (once, in LOADING). Never sent
## by the session; the server's load timeout runs from WELCOME.
func mark_loaded(map_hash: PackedByteArray) -> void:
	if state == State.RECONNECTING:
		_map_hash = map_hash                # not lost: the next WELCOME sends it (ClientRoute)
	if state != State.LOADING or _loaded:
		return
	var b: PackedByteArray = SessionCodec.encode_loaded(map_hash)
	if not b.is_empty():
		_loaded = true
		_map_hash = map_hash
		_view.detail.field_capacity = MapFields.capacities(welcome.map_id)
		_send(Protocol.CH_CONTROL, b)


## DOCTRINE_PICK (NET-46): `doctrine` indexes content.doctrines; a locked pick is final. Taken only in the LOBBY phase.
func pick_doctrine(doctrine: int, lock: bool) -> void:
	var b: PackedByteArray = LobbyState.encode_pick(doctrine, lock)
	if not b.is_empty() and (state == State.LOADING or state == State.PLAYING):
		_send(Protocol.CH_CONTROL, b)


func view() -> NetSimView:
	return _view


func render_tick() -> float:
	return clock.render_tick()


## The tick the client acknowledges: the newest complete one (R0 B.10 A-36).
func ack_tick() -> int:
	return decoder.store.complete_tick


## The sent command's sequence number (the one its COMMAND_RESULT names), -1 when nothing was sent.
func send_command(cmd: Command) -> int:
	if state == State.ENDED or cmd == null:
		return -1
	var seq: int = _cmd_seq & 0xFFFF
	var b: PackedByteArray = CommandCodec.encode_message(seq, maxi(floori(clock.clock), 0), cmd)
	if b.is_empty():
		return -1
	_cmd_seq += 1
	_send(Protocol.CH_CONTROL, b)
	if cmd.kind == Command.Kind.POSSESS:
		prediction.request(seq)
	elif cmd.kind == Command.Kind.RELEASE:
		prediction.on_release_sent()
	elif cmd.kind == Command.Kind.HANDOVER:
		prediction.on_handover_sent()
	return seq


## This tick's pilot input (call before `tick`); a tick without a call reuses the last one under the A-44 mask.
func set_pilot_input(input: PilotInput) -> void:
	pilot_input = input
	_fresh = input != null


func leave(reason: int = Protocol.LeaveReason.TO_MENU) -> void:
	if state == State.LOADING or state == State.PLAYING:
		_send(Protocol.CH_CONTROL, PackedByteArray([Protocol.LEAVE, reason]))
	_set_state(State.ENDED)


## True once PLAYER_STATUS marks the own slot TEAM_OUT (R0 A-209): this client only watches from here on.
func team_out() -> bool:
	var s: int = welcome.slot
	return s >= 0 and s < NetPlayers.SLOTS and _view.players.team_out[s] != 0


## SPECTATE_FOLLOW (NET-26): the spectator camera follows `entity` (an EntityId); 0 = free camera.
func spectate(entity: int) -> void:
	if (welcome.slot == Protocol.SLOT_SPECTATOR or team_out()) and (state == State.LOADING or state == State.PLAYING):
		_send(Protocol.CH_CONTROL, SessionCodec.encode_spectate_follow(entity))


## INTEREST_HINT (R0 A-212): where this client's camera looks, so the server sends tier A / B records and shots there.
## Call as often as wanted; it goes out when a field changed, at most 5 times a second, and again after a WELCOME.
## Values outside V-HINT are ignored.
func set_interest_hint(camera_tier: int, focus_cell: int, altitude_m: int, radius_m: int) -> void:
	var b: PackedByteArray = SessionCodec.encode_interest_hint(camera_tier, focus_cell, altitude_m, radius_m)
	if not b.is_empty():
		_hint = b


func _send_hint(now: float) -> void:
	if _hint != _hint_sent and now - _hint_ms >= HINT_EVERY_MS:
		_hint_sent = _hint
		_hint_ms = now
		_send(Protocol.CH_CONTROL, _hint)


## A reconnect's WELCOME (04 s5.7): the server starts this connection from nothing, so the client does too.
func _reset_world() -> void:
	roster_sync.reset()
	decoder.reset()
	keyframes = KeyframeCodec.new()
	_router = ClientRoute.new()
	lobby = ClientLobby.new()                   # a lobby that closed while away never sends REVEALED again
	_view.reset_state()
	_hint_sent = PackedByteArray()
	_hint_ms = -HINT_EVERY_MS
	_loaded = false


func tick() -> void:
	var t0: int = Time.get_ticks_usec()
	events.clear()
	command_results.clear()
	_transport.poll()
	var now: float = now_ms()
	if _clock_new > _clock_tick:                # the newest only: late packets and a stalled tab's backlog never pull it back
		clock.observe(_clock_new, now)
	clock.advance(now)
	_router.replay_held(self)
	_clock_tick = _clock_new                    # a held snapshot's replay time is no arrival time
	if state == State.LOADING and _loaded and decoder.store.newest_tick > 0:
		_set_state(State.PLAYING)
	if state == State.LOADING or state == State.PLAYING:
		var rq: PackedByteArray = roster_sync.poll(_now_tick())
		if not rq.is_empty():
			_send(Protocol.CH_CONTROL, rq)
		if ticks % ACK_EVERY_TICKS == 0 and decoder.store.complete_tick > 0:
			last_ack = decoder.store.complete_tick
			acks_sent += 1
			_send(Protocol.CH_INPUT, SessionCodec.encode_snapshot_ack(last_ack, keyframes.seq))
		_send_hint(now)
		if ticks % PING_EVERY_TICKS == 0:
			_send(Protocol.CH_INPUT, SessionCodec.encode_ping(int(now) & 0xFFFFFFFF))
	_view.sample(clock.render_tick())
	if state == State.PLAYING:
		clock.feed_lead()
		_predict()
	reconnect.step(self)
	ticks += 1
	last_tick_us = Time.get_ticks_usec() - t0


## Prediction after the view is sampled (pads and wrecks are read from it): INPUT with the pushed ticks, COMMAND(RELEASE)
## on a RELEASE edge (the sim does not act on the bit, 05 C9).
func _predict() -> void:
	var t0: int = Time.get_ticks_usec()
	var n: int = prediction.update(clock.input_tick(), pilot_input, _fresh)
	predict_us = Time.get_ticks_usec() - t0
	_fresh = false
	if prediction.release_pressed:
		var _seq: int = send_command(Command.release(local_player))
	if n > 0:
		var b: PackedByteArray = prediction.sender.build(ack_tick())
		if not b.is_empty():
			_send(Protocol.CH_INPUT, b)


## Local milliseconds: the LocalTransport's virtual clock, else the engine's monotonic clock.
func now_ms() -> float:
	return _clock_src.now_ms() if _clock_src != null else float(Time.get_ticks_usec()) / 1000.0


## One received message (the transport's `packet` signal; also the fuzz entry). Never throws.
func receive(channel: int, bytes: PackedByteArray) -> void:
	packets_in += 1
	if bytes.is_empty() or Protocol.is_client_to_server(bytes[0]) or not _channel_ok(channel, bytes[0]) \
			or bytes.size() > Protocol.max_bytes(bytes[0]) or state == State.ENDED:
		dropped += 1
		return
	_router.route(self, bytes[0], bytes)


# The catalogue's channel, plus a delayed spectator's SNAPSHOTs on CH_EVENTS (reliable, ordered; server/spectator).
func _channel_ok(channel: int, id: int) -> bool:
	return Protocol.channel_allows(channel, id) or (channel == Protocol.CH_EVENTS and id == Protocol.SNAPSHOT \
			and welcome.slot == Protocol.SLOT_SPECTATOR)


func _now_tick() -> int:
	return maxi(floori(clock.clock), 0)


func _send(channel: int, b: PackedByteArray) -> void:
	_transport.send(_server_conn, channel, b, channel == Protocol.CH_CONTROL)


func _set_state(s: int) -> void:
	if s == state:
		return
	state = s
	state_changed.emit(s)


func _on_connected(conn: int) -> void:
	_server_conn = conn
	var b: PackedByteArray = _hello_bytes()
	if (state == State.CONNECTING or state == State.RECONNECTING) and not b.is_empty():
		_send(Protocol.CH_CONTROL, b)
		reconnect.note_connected(now_ms())


func _on_disconnected(_c: int, _reason: int) -> void:
	prediction.suspend()
	if state == State.LOADING or state == State.PLAYING:
		_set_state(State.RECONNECTING)
	elif state == State.CONNECTING:
		_set_state(State.RECONNECTING if reconnect.can_retry() else State.ENDED)   # a lost first WELCOME (A-194)


func _on_packet(_c: int, channel: int, bytes: PackedByteArray) -> void:
	receive(channel, bytes)
