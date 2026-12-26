class_name ServerSession extends RefCounted
## The authoritative match loop (04 s7; NET-15): one `tick()` per 30 Hz physics tick, in this order, each phase timed by
## `budget` (TickBudget):
##   1 POLL: every listener's poll(); its signals only gate, parse and queue on the ClientLink (never the sim).
##   2 COMMANDS: per peer in connection order: HELLO -> WELCOME / REFUSE, LOADED -> join, control (INTEREST_HINT,
##     REQUEST_KEYFRAME, LEAVE), then its COMMANDs into SimWorld.apply_command (COMMAND_RESULT for POSSESS / RELEASE /
##     HANDOVER and every rejection). ProtocolValidator (NET-16) slots in before apply_command.
##   3 INPUTS: INPUT into the peer's InputBuffer (epoch = the slot's possession count), SNAPSHOT_ACK, PING -> PONG; then
##     one PILOT_INPUT per possessing human slot whose input for the tick being simulated arrived (HandoffFlow.feed_pilot;
##     a silent pilot is the sim's, 05 C13).
##   4 SIM: SimWorld.step() only. The AiDriver is attached once with set_ai_hook in _init and runs inside step() (R0 B.5
##     steps 3-4, C2-04); the session never calls it, except `add_bot`, which forwards to AiDriver.add_bot.
##   5-6 INTEREST, SNAPSHOTS, EVENTS (ServerFeed): drain events once, fill the frame, prepare_tick once, interest per peer
##     with ENTITY_META, then KEYFRAME blocks / SNAPSHOTs, then RELEASED / POSSESS_ACK (HandoffFlow),
##     then EVENTS + PROJECTILE_BATCH and ROSTER_REMOVE. Events are
##     routed after the snapshots (04 s7 lists them first) so META precedes and REMOVE trails every event on channel 3.
##   REPLAY: ReplayWriter.record_tick(codec, tick, Interest.all_ids, roster, events, shots) when a writer is set (NET-51).
##   HOUSEKEEPING: link timers every tick (ClientLink.update), closed links dropped.
## Determinism: peers are kept in connection order; time is the LocalClock of a LocalTransport listener, else the engine's.

const SLOTS: int = 8
const TRANSPORT_SHIFT: int = 16
const NO_SEAT: int = -1

var budget: TickBudget = TickBudget.new()
var feed: ServerFeed
var handoff: HandoffFlow = HandoffFlow.new()    ## POSSESS_ACK / RELEASED, silent pilot, disconnect (NET-19, server/handoff)
var phase: int = Protocol.SessionPhase.PLAYING  ## MatchLifecycle drives it (NET-22); the world steps only while PLAYING
var limits: LinkLimits
var lobby: LobbyPhase = null                ## the matchmade LOBBY (MatchLifecycle sets it, NET-46)
var reconnect: ReconnectFlow                    ## session secrets, grace timers, PLAYER_STATUS (NET-20, server/reconnect)
var spectators: Spectators                      ## spectator admission and delay buffers (NET-26, server/spectator)
var team_out: TeamOut = TeamOut.new()           ## defeated teams whose players watch in place (NET-70)
var replay: ReplayWriter = null             ## opened by the caller (offline host / match process); null = no recording
var tokens: JoinTokenVerifier = null        ## set by a matchmade process: HELLO needs a valid JoinToken (NET-27)
var content_hash: PackedByteArray = PackedByteArray()   ## HELLO must match when set (empty: any)
var map_id: String = "tiny_test"
var map_hash: PackedByteArray = PackedByteArray()
var last_events: Array[SimEvent] = []       ## the tick's drained events (tests, replay)
var refused: int = 0
var commands_applied: int = 0
var commands_rejected: int = 0
var stats: SessionStats = SessionStats.new()    ## the match's counters for metrics and the summary (NET-35)
var seat_slot: PackedInt32Array = PackedInt32Array()     ## human seats in claim order (add_human_seat)
var seat_team: PackedInt32Array = PackedInt32Array()
var seat_key: PackedInt32Array = PackedInt32Array()      ## the peer holding the seat, 0 = free
var slot_name: PackedStringArray = PackedStringArray()   ## per slot: WELCOME players[].name of a human ("" none)
var bot_slot: PackedInt32Array = PackedInt32Array()
var bot_tier: PackedInt32Array = PackedInt32Array()
var possessed: PackedInt32Array = PackedInt32Array()     ## per slot: EntityId the slot possesses, 0 none (POSSESSED / RELEASED)
var epoch: PackedInt32Array = PackedInt32Array()         ## per slot: possession epoch (u16, +1 per possession, 04 s5.2)

var _world: SimWorld
var _ai: AiDriver
var _content: ContentSet
var _transports: Array[Transport] = []
var _peers: Array[ServerPeer] = []
var _by_key: Dictionary[int, ServerPeer] = {}
var _clock: LocalClock = null
var _last_tick: int = -1
var _match_slots: PackedInt32Array = PackedInt32Array()
var _validator: ProtocolValidator = null


## `ai` (null: a bare AiDriver) is attached to `world` here, once (04 s7, R0 C2-04).
func _init(sim_world: SimWorld, content: ContentSet, driver: AiDriver = null, defs: NetDefs = null) -> void:
	_world = sim_world
	_content = content
	_ai = driver if driver != null else AiDriver.new()
	_ai.bind_profiles(content)
	_world.set_ai_hook(_ai)
	feed = ServerFeed.new(content, defs)
	limits = LinkLimits.from_defs(content.rules, content.match_rules)
	reconnect = ReconnectFlow.new(content, _ai)
	spectators = Spectators.new(content)
	var _h: int = map_hash.resize(Protocol.HASH_BYTES)
	var _a: int = possessed.resize(SLOTS)
	var _b: int = epoch.resize(SLOTS)
	var _n: int = slot_name.resize(SLOTS)


func world() -> SimWorld:
	return _world


## The 04 s11.3 ProtocolValidator (built on first use: the world's map is loaded by then).
func validator() -> ProtocolValidator:
	if _validator == null:
		_validator = ProtocolValidator.new(_world, _content)
	return _validator


func ai() -> AiDriver:
	return _ai


func peers() -> Array[ServerPeer]:
	return _peers


## The peer seated at player `slot`, or null.
func peer_of_slot(slot: int) -> ServerPeer:
	for p: ServerPeer in _peers:
		if p.link.slot == slot and p.link.state < ClientLink.State.CLOSING:
			return p
	return null


func epoch_of(slot: int) -> int:
	return epoch[slot] if slot >= 0 and slot < SLOTS else 0


func possessed_of(slot: int) -> int:
	return possessed[slot] if slot >= 0 and slot < SLOTS else EntityId.NULL_ID


## WELCOME players[].doctrine: hidden until the LOBBY_STATE reveal, then the world's (index into content.doctrines).
func doctrine_index(slot: int) -> int:
	if phase < Protocol.SessionPhase.LOADING:
		return Protocol.DOCTRINE_HIDDEN
	var ps: PlayerStateView = _world.view().player_state(slot)
	if ps != null and not ps.unknown:
		for i: int in _content.doctrines.size():
			if _content.doctrines[i].id == ps.doctrine:
				return i
	return Protocol.DOCTRINE_HIDDEN


## Adds a listener; its signals feed the links (04 s7 `_on_packet`). The first LocalTransport's clock is the session clock.
func add_transport(t: Transport) -> void:
	var ti: int = _transports.size()
	_transports.append(t)
	if _clock == null and t is LocalTransport:
		_clock = (t as LocalTransport).clock
	var _a: int = t.connected.connect(_on_connected.bind(ti))
	var _b: int = t.disconnected.connect(_on_disconnected.bind(ti))
	var _c: int = t.packet.connect(_on_packet.bind(ti))


## A human seat: player `slot` on `team`, handed to the next accepted HELLO in add order.
func add_human_seat(slot: int, team: int) -> void:
	var _a: bool = seat_slot.push_back(slot)
	var _b: bool = seat_team.push_back(team)
	var _c: bool = seat_key.push_back(0)
	_note_slot(slot)


## Bot `slot` of `difficulty` (a bot_profiles.json tier id: easy, normal, hard, brutal): forwards to AiDriver.add_bot
## (04 s8; R0 C2-04, A-181). Bots have no ClientLink; their commands go through the sim's CommandSink inside step().
## A bad slot or unknown difficulty is a caller bug: Log.error and no change (R0 A-180).
func add_bot(slot: int, difficulty: StringName) -> void:
	if not MatchConfig.is_tier(difficulty, _content) or slot < 0 or slot >= SLOTS:
		Log.error(&"server", "add_bot: bad slot %d or difficulty %s" % [slot, difficulty])
		return
	_ai.add_bot(slot, difficulty)
	var tier: int = ProductionParams.TIERS.find(String(difficulty))
	var i: int = bot_slot.find(slot)
	if i >= 0:
		bot_tier[i] = tier
	else:
		var _a: bool = bot_slot.push_back(slot)
		var _b: bool = bot_tier.push_back(tier)
	_note_slot(slot)


## Withdraws `slot`'s unclaimed human seat (slot filling: a player who never joined is replaced by a bot).
func drop_human_seat(slot: int) -> void:
	var i: int = seat_slot.find(slot)
	if i >= 0 and seat_key[i] == 0:
		seat_slot.remove_at(i)
		seat_team.remove_at(i)
		seat_key.remove_at(i)


## Session milliseconds (link timers): the LocalTransport clock, else the engine's monotonic clock.
func now_ms() -> int:
	return int(_clock.now_ms()) if _clock != null else Time.get_ticks_msec()


func tick() -> void:
	budget.begin()
	spectators.advance(self)
	for t: Transport in _transports:
		t.poll()
	budget.mark(TickBudget.Phase.POLL)
	var now: int = now_ms()
	for p: ServerPeer in _peers:
		ServerIngress.pump_link(self, p, now, _world.tick())
	budget.mark(TickBudget.Phase.COMMANDS)
	for p: ServerPeer in _peers:
		ServerIngress.pump_inputs(self, p, _world.tick() + 1, now)
	budget.mark(TickBudget.Phase.INPUTS)
	if phase == Protocol.SessionPhase.PLAYING:
		_world.step()
	budget.mark(TickBudget.Phase.SIM)
	var t: int = _world.tick()
	var fresh: bool = t > 0 and t != _last_tick
	last_events = _world.drain_events()
	_lifecycle(last_events)
	team_out.track(self)
	if fresh:
		_feed(t)
	else:
		for k: int in 4:
			budget.mark(TickBudget.Phase.INTEREST + k)
	_last_tick = t
	reconnect.update(self, t)
	_govern()
	_housekeeping(now)
	budget.mark(TickBudget.Phase.HOUSEKEEPING)
	budget.end()


func _feed(t: int) -> void:
	feed.prepare(_world, t, last_events)
	for p: ServerPeer in _peers:
		if p.is_playing():
			feed.assign(p, t, possessed_of(p.link.slot))
	budget.mark(TickBudget.Phase.INTEREST)
	stats.snapshot_begin()
	for p: ServerPeer in _peers:
		if p.is_playing():
			feed.send_world(p, _world, t, possessed_of(p.link.slot), _match_slots)
	stats.snapshot_end()
	budget.mark(TickBudget.Phase.SNAPSHOTS)
	handoff.send(self, t)
	feed.route(_peers, t, last_events)
	budget.mark(TickBudget.Phase.EVENTS)
	if replay != null:
		replay.record_tick(feed.codec, t, feed.interest.all_ids, feed.filler.roster, last_events, feed.shots.buffer)
	budget.mark(TickBudget.Phase.REPLAY)


## POSSESSED / RELEASED keep the per-slot possession and its epoch (HandoffFlow.track); MATCH_END ends the phase.
func _lifecycle(events: Array[SimEvent]) -> void:
	handoff.track(self, events)
	for e: SimEvent in events:
		if e.kind == SimEvent.Kind.MATCH_END:
			phase = Protocol.SessionPhase.ENDED


func _housekeeping(now: int) -> void:
	if _last_tick % GhostMemory.PERIOD_TICKS == 0:
		_validator_observe()
	var k: int = 0
	while k < _peers.size():
		var p: ServerPeer = _peers[k]
		p.link.update(now)
		if p.link.is_closed():
			HandoffFlow.leave(self, p)
			reconnect.gone(self, p, now)
			if p.spectating:
				spectators.gone(self, p)
			_release_seat(p)
			validator().forget_connection(p.key)
			stats.retire(p)
			_log_left(p)
			var _e: bool = _by_key.erase(p.key)
			_peers.remove_at(k)
		else:
			k += 1


func tick_hz() -> int:
	return _content.rules.tick_hz


func _log_left(p: ServerPeer) -> void:
	var kicked: bool = p.link.close_reason == ClientLink.CloseReason.KICKED
	ServerLog.event(Log.Level.WARN if kicked else Log.Level.INFO, &"peer_left", {"conn": p.link.conn, "slot": p.link.slot,
			"reason": str(ClientLink.CloseReason.find_key(p.link.close_reason)).to_lower(), "strikes": p.link.strikes})


## Every peer's governor sees this tick's bytes: the only `Transport.stats` reader of the link (04 s4.2; NET-09 G4).
func _govern() -> void:
	for p: ServerPeer in _peers:
		var was: int = p.governor.level
		var level: int = p.governor.observe(p.wire(), p.link.conn)
		if level != was:
			ServerLog.event(Log.Level.WARN, &"governor", {"conn": p.link.conn, "slot": p.link.slot, "from": was, "level": level,
					"bytes_per_s": p.governor.rate_bps()})


## Seats the peer at a free human seat, one nobody has used yet before any other; NO_SEAT when the match is full. A seat in
## its reconnect grace is not free once its player has sent LOADED: it is taken back by its secret or its user's token only.
func claim_seat(p: ServerPeer) -> int:
	var seat: int = NO_SEAT
	for i: int in seat_slot.size():
		if seat_key[i] != 0 or reconnect.held(seat_slot[i]):
			continue
		var unused: bool = reconnect.status[seat_slot[i]] == ReconnectFlow.NO_STATUS
		if seat == NO_SEAT or unused:
			seat = i
		if unused:
			break
	if seat != NO_SEAT:
		seat_key[seat] = p.key
	return seat


## Seats the peer at the player slot its JoinToken names; NO_SEAT when that is no free human seat.
func claim_slot(p: ServerPeer, slot: int) -> int:
	var i: int = seat_slot.find(slot)
	if i < 0 or seat_key[i] != 0:
		return NO_SEAT
	seat_key[i] = p.key
	return i


func _release_seat(p: ServerPeer) -> void:
	for i: int in seat_key.size():
		if seat_key[i] == p.key:
			seat_key[i] = 0


func _note_slot(slot: int) -> void:
	if not _match_slots.has(slot):
		var _a: bool = _match_slots.push_back(slot)
		_match_slots.sort()


## The match's player slots (seats and bots, ascending).
func match_slots() -> PackedInt32Array:
	return _match_slots


func _on_connected(conn: int, ti: int) -> void:
	var key: int = (ti << TRANSPORT_SHIFT) | conn
	if _by_key.has(key):
		return
	var p: ServerPeer = ServerPeer.new(key, ClientLink.new(conn, _transports[ti], limits, now_ms()))
	_by_key[key] = p
	_peers.append(p)


func _on_disconnected(conn: int, _reason: int, ti: int) -> void:
	var p: ServerPeer = _by_key.get((ti << TRANSPORT_SHIFT) | conn)
	if p != null:
		p.link.on_transport_closed()


func _on_packet(conn: int, channel: int, bytes: PackedByteArray, ti: int) -> void:
	var p: ServerPeer = _by_key.get((ti << TRANSPORT_SHIFT) | conn)
	if p != null:
		var _v: ClientLink.Verdict = p.link.on_packet(channel, bytes, now_ms())


## Ghost memory (V-ORD): what every seated team sees, sampled every GhostMemory.PERIOD_TICKS.
func _validator_observe() -> void:
	var teams: PackedInt32Array = PackedInt32Array()
	var view: SimView = _world.view()
	for slot: int in _match_slots:
		var ps: PlayerStateView = view.player_state(slot)
		if ps != null and not ps.unknown and not teams.has(ps.team):
			var _a: bool = teams.push_back(ps.team)
	validator().observe(_last_tick, teams)
