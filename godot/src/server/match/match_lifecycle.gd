class_name MatchLifecycle extends RefCounted
## The process-level match state machine (04 s8; NET-22) over one ServerSession: POOLED -> ALLOCATED -> LOBBY -> LOADING
## -> COUNTDOWN -> PLAYING -> ENDED | ABORTED -> REPORTED. `tick()` replaces `ServerSession.tick()`: it runs the session,
## then advances the phase on `ServerSession.now_ms()`. The session's `phase` is kept equal to `phase` (the world steps only
## while PLAYING). Peers get MATCH_STATE on every phase or loaded-mask change and MATCH_END once, on the control channel.
## The LOBBY doctrine pick is `lobby` (LobbyPhase, NET-46); clients load the map meanwhile.
## Start the session's world with `MatchConfig.new_world` so the hard end and Core Exposure are the config's.

var session: ServerSession
var config: MatchConfig = null
var lobby: LobbyPhase = null                ## set by `allocate`
var phase: int = Protocol.SessionPhase.POOLED
var end_reason: int = -1                    ## Protocol.MatchEndReason once ENDED / ABORTED
var result: MatchResult = null              ## the sim's result, for the MATCH_END and the FleetManager POST
var result_hash: PackedByteArray = PackedByteArray()
var match_end: PackedByteArray = PackedByteArray()   ## the MATCH_END bytes sent to the peers

var _content: ContentSet
var _since_ms: int = 0                      ## entry into the current phase
var _pick_ms: int = -1                      ## LOBBY: when the doctrine window opened, -1 before
var _gone_ms: int = -1                      ## PLAYING: since when no human is connected, -1 while one is
var _joined: bool = false
var _sent: Dictionary[int, int] = {}        ## peer key -> phase << 8 | loaded mask last sent


func _init(p_session: ServerSession, content: ContentSet) -> void:
	session = p_session
	_content = content
	session.phase = phase


## POOLED -> ALLOCATED: seats the config's humans, applies its session and validator settings and, for a config with a
## `match_id`, builds `session.tokens`. False (Log.error, no change) when not POOLED or the config is invalid.
func allocate(p_config: MatchConfig) -> bool:
	var problems: PackedStringArray = p_config.validate(_content)
	if phase != Protocol.SessionPhase.POOLED or not problems.is_empty():
		Log.error(&"server", "allocate refused: phase %d, %s" % [phase, ", ".join(problems)])
		return false
	config = p_config
	for i: int in config.player_slot.size():
		session.add_human_seat(config.player_slot[i], config.player_team[i])
		session.slot_name[config.player_slot[i]] = config.player_name[i]
	lobby = LobbyPhase.new(_content, config)
	session.lobby = lobby
	session.content_hash = _content.content_hash
	session.map_id = config.map_id
	var terrain_hash: String = session.world().terrain().map_hash
	if terrain_hash.length() == Protocol.HASH_BYTES * 2:
		session.map_hash = terrain_hash.hex_decode()
	session.limits.load_timeout_ms = roundi(config.load_timeout_s * 1000.0)
	session.spectators.max_count = config.spectators_max
	session.spectators.delay_ticks = config.spectator_delay_ticks
	session.reconnect.grace_ticks = mini(roundi(config.reconnect_grace_s * float(_content.rules.tick_hz)), 0xFFFF)
	var adjutant: Adjutant = session.ai().adjutant()
	if adjutant != null:                        # PLAYER_STATUS and the caretaker read one grace time (05 s9)
		adjutant.prm.grace_ticks = session.reconnect.grace_ticks
	var v: ProtocolValidator = session.validator()
	v.adjutant_policy = config.adjutant_policy
	v.ranked = config.ranked
	v.debug_commands = config.debug_commands
	for slot: int in config.player_slot:
		v.set_auto_economy(slot, lobby.auto_economy(slot))
	session.spectators.force_delay = str(config.mode).begins_with("pvp_")
	_bind_match_id(config.match_id)
	if session.tokens != null:
		for user: String in config.player_user_id:
			session.tokens.reserve(JoinToken.uuid_bytes(user))
	_enter(Protocol.SessionPhase.ALLOCATED)
	return true


# An allocated match (it has a match id) is matchmade: every HELLO then needs a JoinToken for it (NET-27, token/MODULE.md).
# Unusable environment keys leave a verifier that accepts nothing and that ServerMain.start refuses (exit 3).
func _bind_match_id(match_id: String) -> void:
	if not match_id.is_empty():
		session.tokens = JoinTokenVerifier.new(JoinKeys.from_env(), JoinToken.uuid_bytes(match_id), _content.content_hash)


## One session tick, then the phase machine.
func tick() -> void:
	session.tick()
	var now: int = session.now_ms()
	match phase:
		Protocol.SessionPhase.ALLOCATED:
			_enter(Protocol.SessionPhase.LOBBY)
		Protocol.SessionPhase.LOBBY:
			_lobby(now)
		Protocol.SessionPhase.LOADING:
			if _loaded_mask() == _connected_mask() or _passed(now, _since_ms, config.load_timeout_s):
				_enter(Protocol.SessionPhase.COUNTDOWN)
		Protocol.SessionPhase.COUNTDOWN:
			if _passed(now, _since_ms, config.countdown_s):
				_enter(Protocol.SessionPhase.PLAYING)
				_start_auto_economy()
		Protocol.SessionPhase.PLAYING:
			_playing(now)
	if phase >= Protocol.SessionPhase.LOBBY and phase <= Protocol.SessionPhase.PLAYING:
		_send_state(now)


## Human seats with a connected peer.
func connected_humans() -> int:
	var n: int = 0
	for key: int in session.seat_key:
		if key != 0:
			n += 1
	return n


## Ends a running or pending match without a winner (ABORTED), e.g. ADMIN or ABANDONED.
func abort(reason: int = Protocol.MatchEndReason.ABANDONED) -> void:
	if phase >= Protocol.SessionPhase.ALLOCATED and phase <= Protocol.SessionPhase.PLAYING:
		_finish(Protocol.SessionPhase.ABORTED, reason)


## ENDED / ABORTED -> REPORTED: the caller POSTed `result` (NET-28).
func mark_reported() -> void:
	if phase == Protocol.SessionPhase.ENDED or phase == Protocol.SessionPhase.ABORTED:
		_enter(Protocol.SessionPhase.REPORTED)


func _enter(next: int) -> void:
	phase = next
	session.phase = next
	_since_ms = session.now_ms()


func _passed(now: int, since: int, seconds: float) -> bool:
	return now - since >= roundi(seconds * 1000.0)


# The window opens when every human is connected or the join window expires, and lasts `doctrine_pick_s` or until every
# connected human has locked (R0 C2-16). Nobody joining in time aborts the match.
func _lobby(now: int) -> void:
	var humans: int = config.player_slot.size()
	var here: int = connected_humans()
	_joined = _joined or here > 0
	var expired: bool = _passed(now, _since_ms, config.join_window_s)
	if _pick_ms < 0:
		if humans > 0 and expired and not _joined:
			abort()
			return
		if here >= humans or expired:
			_pick_ms = now
	if _pick_ms >= 0 and (_passed(now, _pick_ms, config.doctrine_pick_s)
			or ((here > 0 or humans == 0) and lobby.all_locked(session))):
		lobby.reveal()
		_fill_slots()
		lobby.send(session, 0)                  # REVEALED, once, ahead of MATCH_STATE(LOADING)
		_enter(Protocol.SessionPhase.LOADING)
	else:
		lobby.send(session, _pick_left(now))


func _pick_left(now: int) -> int:
	if _pick_ms < 0:
		return LobbyState.NOT_STARTED
	var left_ms: int = maxi(roundi(config.doctrine_pick_s * 1000.0) - (now - _pick_ms), 0)
	return mini(roundi(float(left_ms * _content.rules.tick_hz) / 1000.0), LobbyState.NOT_STARTED - 1)


# LOBBY -> LOADING: every slot gets a player and its start kit; a slot whose human was never seated, or quit, is a bot
# (04 s8; R0 B.41 A-201). A seated human without a link keeps the seat: flagged disconnected, so the caretaker waits it out.
func _fill_slots() -> void:
	var world: SimWorld = session.world()
	var sorted: PackedInt32Array = config.slots.duplicate()
	sorted.sort()
	for slot: int in sorted:
		var here: bool = LobbyPhase.connected(session, slot)
		var human: bool = here or LobbyPhase.held(session, slot)
		if not human:
			session.drop_human_seat(slot)
		world.add_player(slot, config.team_of(slot), lobby.doctrine_id(slot),
				PlayerTable.KIND_HUMAN if human else PlayerTable.KIND_BOT)
		if human and not here:
			world.remove_player(slot)               # add_player says connected: the grace and the caretaker read this
		if not human:
			session.add_bot(slot, config.bot_tier)
			session.validator().set_auto_economy(slot, false)
		if not StartKits.place(world, config.map_id, slot):
			Log.error(&"server", "start kit of slot %d does not fit on %s" % [slot, config.map_id])


# The "Auto economy" preference takes effect at tick 0 as the player's own SET_ADJUTANT, so SimView, PLAYER_STATUS and
# the lobby tag agree (04 s8); the player can turn it off like any other.
func _start_auto_economy() -> void:
	for slot: int in config.player_slot:
		if not lobby.auto_economy(slot) or session.world().view().player_state(slot).kind != PlayerTable.KIND_HUMAN:
			continue                            # a human who dropped after the reveal keeps the tag, so the profile too
		var cmd: Command = Command.set_adjutant(slot, true, ProtocolValidator.PROFILE_ECONOMY, AdjutantParams.TOGGLES_ALL)
		cmd.player = slot
		var res: CommandResult = session.world().apply_command(cmd)
		if res.code != CommandResult.Code.ACCEPTED:
			Log.error(&"server", "auto economy of slot %d refused: code %d" % [slot, res.code])


# MATCH_END from the sim (cores, hard end, surrender) ends the match; all humans gone for the grace window abandons it.
func _playing(now: int) -> void:
	if session.phase == Protocol.SessionPhase.ENDED:
		_finish(Protocol.SessionPhase.ENDED, session.world().judge().end_reason())
		return
	if config.player_slot.is_empty() or connected_humans() > 0:
		_gone_ms = -1
	elif _gone_ms < 0:
		_gone_ms = now
	if _gone_ms >= 0 and _passed(now, _gone_ms, config.reconnect_grace_s):
		abort()


func _finish(next: int, reason: int) -> void:
	end_reason = reason
	_enter(next)
	result = session.world().match_result()
	if next == Protocol.SessionPhase.ABORTED:
		result.winner_team = -1
	result_hash = MatchEndMsg.result_hash(config.match_id, result)
	match_end = MatchEndMsg.encode(result, reason, config.team_count, result_hash)
	var state: PackedByteArray = SessionCodec.encode_match_state(Protocol.SessionPhase.ENDED, session.world().tick(), 0,
			_loaded_mask())
	for p: ServerPeer in session.peers():
		if _listening(p):
			p.send(Protocol.CH_CONTROL, state)
			p.send(Protocol.CH_CONTROL, match_end)


static func _listening(p: ServerPeer) -> bool:
	return p.link.state >= ClientLink.State.LOADING and p.link.state < ClientLink.State.CLOSING


func _connected_mask() -> int:
	var mask: int = 0
	for i: int in session.seat_slot.size():
		if session.seat_key[i] != 0:
			mask |= 1 << session.seat_slot[i]
	return mask


func _loaded_mask() -> int:
	var mask: int = 0
	for p: ServerPeer in session.peers():
		if p.link.state == ClientLink.State.PLAYING and not p.spectating:
			mask |= 1 << p.link.slot
	return mask


# MATCH_STATE on change (04 s2.3); the PLAYING one is ServerFeed's, sent with each peer's join keyframe.
func _send_state(now: int) -> void:
	var mask: int = _loaded_mask()
	var key: int = phase << 8 | mask
	var left_ms: int = 0
	if phase == Protocol.SessionPhase.COUNTDOWN:
		left_ms = maxi(roundi(config.countdown_s * 1000.0) - (now - _since_ms), 0)
	var ticks: int = roundi(float(left_ms * _content.rules.tick_hz) / 1000.0)
	for p: ServerPeer in session.peers():
		if _listening(p) and _sent.get(p.key, -1) != key:
			_sent[p.key] = key
			if phase != Protocol.SessionPhase.PLAYING:
				p.send(Protocol.CH_CONTROL, SessionCodec.encode_match_state(phase, session.world().tick(), ticks, mask))
