class_name ServerIngress extends RefCounted
## Steps 2-3 of ServerSession.tick() (04 s7, s2.2; NET-15), static: everything a peer's ClientLink queued since the last
## tick, applied in a fixed order. `pump_link`: HELLO -> WELCOME (a free human seat; with `ServerSession.tokens`, the
## JoinToken's seat) or REFUSE (VERSION, CONTENT_HASH, TOKEN_INVALID, TOKEN_EXPIRED,
## MATCH_ENDED, MATCH_FULL: no seat, the spectator cap or an ADMIN role; RATE_LIMIT: kicked < 60 s ago; a SPECTATOR
## role is `server/spectator`'s; a
## reconnect by session id + secret or by the bound user's token takes its seat back, NET-20); LOADED -> join (fresh peer state, keyframe
## policy started, link PLAYING); control (INTEREST_HINT -> interest knobs, REQUEST_KEYFRAME -> KeyframePolicy.request,
## LEAVE -> close; SPECTATE_FOLLOW -> a spectator's camera; DOCTRINE_PICK -> `server/lobby`; CHAT, QUICK_PING are
## NET-21's and are dropped here);
## COMMANDs -> SimWorld.apply_command. `pump_inputs`: INPUT -> InputBuffer, SNAPSHOT_ACK / INPUT ack -> BaselineStore.ack,
## PING -> PONG, then the possessing slot's PILOT_INPUT for the tick being simulated when it arrived (HandoffFlow).

const HINT_BYTES: int = 8                   ## INTEREST_HINT: id, camera_tier u8, focus_cell u16, altitude_m u16, radius_m u16
const REQUEST_BYTES: int = 2
const LEAVE_BYTES: int = 2


static func pump_link(s: ServerSession, p: ServerPeer, now_ms: int, tick: int) -> void:
	var link: ClientLink = p.link
	if link.state == ClientLink.State.PRE_HELLO and link.hello != null:
		_hello(s, p, now_ms, tick)
	if link.state == ClientLink.State.LOADED:
		_join(s, p, tick)
	for b: PackedByteArray in link.take_control():
		if b[0] == Protocol.DOCTRINE_PICK and s.lobby != null and s.phase == Protocol.SessionPhase.LOBBY:
			s.lobby.submit(link.slot, b)        # V-LOBBY; any other time it is ignored, never a strike
		_control(p, b, tick)
	var cmds: Array[Command] = link.take_commands()
	var seqs: PackedInt32Array = link.taken_seqs
	for i: int in cmds.size():
		_command(s, p, cmds[i], seqs[i], now_ms)
	if link.is_closed():
		HandoffFlow.leave(s, p)                 # 05 C12 in this tick's step (transport closed or LEAVE)


static func _hello(s: ServerSession, p: ServerPeer, now_ms: int, tick: int) -> void:
	var h: HelloMsg = p.link.hello
	var reason: int = -1
	if h.version != Protocol.PROTOCOL_VERSION:
		reason = Protocol.RefuseReason.VERSION
	elif not s.content_hash.is_empty() and h.content_hash != s.content_hash:
		reason = Protocol.RefuseReason.CONTENT_HASH
	elif s.phase >= Protocol.SessionPhase.ENDED:
		reason = Protocol.RefuseReason.MATCH_ENDED
	elif h.role == Protocol.Role.SPECTATOR:
		s.spectators.admit(s, p, h, _welcome(s, p, now_ms, tick), now_ms)
		return
	elif h.role != Protocol.Role.PLAYER:
		reason = Protocol.RefuseReason.MATCH_FULL
	# A valid session id + secret is the proof of a reconnect and needs no token (the join token is one-shot and short).
	var back: int = s.reconnect.slot_of(h) if reason < 0 else ReconnectFlow.NO_SLOT
	if reason < 0 and back < 0 and s.tokens == null and h.session_id != 0:
		reason = Protocol.RefuseReason.TOKEN_INVALID          # a used or wrong secret never claims a seat
	var by_token: bool = back < 0 and s.tokens != null
	if reason < 0 and by_token:
		reason = _token_refusal(s.tokens, h)
	var claims: JoinToken = s.tokens.claims if reason < 0 and by_token else null
	var seat: int = ServerSession.NO_SEAT
	var want: int = claims.slot if claims != null else back
	if reason < 0 and s.reconnect.banned(s, want, now_ms):
		reason = Protocol.RefuseReason.RATE_LIMIT
	if reason < 0:
		seat = s.claim_seat(p) if want < 0 else s.reconnect.seize(s, p, want)
	if reason < 0 and seat == ServerSession.NO_SEAT:
		reason = Protocol.RefuseReason.MATCH_FULL
	if reason >= 0:
		s.refused += 1
		p.link.refuse(reason, Protocol.PROTOCOL_VERSION, "", now_ms)
		return
	var w: WelcomeInfo = _welcome(s, p, now_ms, tick)
	w.slot = s.seat_slot[seat]
	w.team = s.seat_team[seat]
	p.reconnecting = p.reconnecting or back >= 0
	w.session_id = s.reconnect.issue(w.slot, h.secret if back >= 0 else PackedByteArray())
	w.secret = s.reconnect.secret_of(w.slot)
	if not p.link.accept(w, now_ms):
		s.seat_key[seat] = 0
	elif claims != null:
		s.tokens.commit(claims)


## The fields every WELCOME shares; slot, team and credentials are the caller's.
static func _welcome(s: ServerSession, p: ServerPeer, now_ms: int, tick: int) -> WelcomeInfo:
	var w: WelcomeInfo = WelcomeInfo.new()
	w.conn_id = p.link.conn & 0xFFFF
	w.tick = tick
	w.server_ms = now_ms & 0xFFFFFFFF
	w.map_id = s.map_id
	w.map_hash = s.map_hash
	_players(s, w)
	return w


## -1 when the HELLO's JoinToken seats a player, else the REFUSE reason. A token for another role than PLAYER never does
## (a spectator goes to Spectators.admit).
static func _token_refusal(tokens: JoinTokenVerifier, h: HelloMsg) -> int:
	var r: JoinTokenVerifier.Outcome = tokens.check(h.token, tokens.now_s())
	if r != JoinTokenVerifier.Outcome.OK:
		var name: String = JoinTokenVerifier.Outcome.find_key(r)
		Log.warn(&"server", "HELLO refused: join token %s" % name)
		return JoinTokenVerifier.refuse_reason(r)
	if tokens.claims.role != Protocol.Role.PLAYER:
		Log.warn(&"server", "HELLO refused: join token for a non-player role")
		return Protocol.RefuseReason.TOKEN_INVALID
	return -1


## WELCOME players[]: every human seat and every bot, by slot (doctrine hidden until the LOBBY_STATE reveal). Before the
## lobby closes the config's player-less slots are listed OPEN, so the client has their teams for the bots they become.
static func _players(s: ServerSession, w: WelcomeInfo) -> void:
	var view: SimView = s.world().view()
	for slot: int in s.match_slots():
		var seat: int = s.seat_slot.find(slot)
		if seat >= 0:
			w.add_player(slot, s.seat_team[seat], Protocol.PlayerKind.HUMAN, s.doctrine_index(slot), 0, s.slot_name[slot])
		else:
			w.add_player(slot, view.player_state(slot).team, Protocol.PlayerKind.BOT, s.doctrine_index(slot), 0, "")
	if s.lobby != null and not s.lobby.revealed:
		for slot: int in s.lobby.open_slots():
			w.add_player(slot, s.lobby.team_of(slot), Protocol.PlayerKind.OPEN, Protocol.DOCTRINE_HIDDEN, 0, "")


static func _join(s: ServerSession, p: ServerPeer, tick: int) -> void:
	if p.spectating:
		s.spectators.join(s, p, tick)
		return
	if s.tokens != null:
		s.tokens.confirm(p.link.slot)           # LOADED retires the seat's token, whatever this link proved (A-194)
	HandoffFlow.rejoin(s, p)
	s.reconnect.joined(s, p)
	p.begin_play(p.link.slot, p.link.team, tick)
	p.inputs.begin_epoch(s.epoch_of(p.link.slot))
	s.team_out.mark(p)
	p.link.start_playing()
	ServerLog.event(Log.Level.INFO, &"peer_joined", {"conn": p.link.conn, "slot": p.link.slot})


static func _control(p: ServerPeer, b: PackedByteArray, tick: int) -> void:
	if p.spectating and not Spectators.is_own_control(b[0]):
		return
	match b[0]:
		Protocol.SPECTATE_FOLLOW:
			Spectators.follow(p, b)
		Protocol.INTEREST_HINT:
			if b.size() == HINT_BYTES and b[1] <= InterestClient.CameraTier.COMMANDER:
				p.interest.camera_tier = b[1]
				var cell: int = b.decode_u16(2)
				p.interest.focus_cell = cell if cell < Codec.CELL_COUNT else InterestClient.NONE
		Protocol.REQUEST_KEYFRAME:
			if b.size() == REQUEST_BYTES and p.link.state == ClientLink.State.PLAYING:
				var _ok: bool = p.keyframes.request(b[1], tick)
		Protocol.LEAVE:
			if b.size() == LEAVE_BYTES:
				p.quit = b[1] == Protocol.LeaveReason.QUIT
				p.link.transport.close(p.link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
				p.link.on_transport_closed()


## One COMMAND: PILOT_INPUT never travels as a COMMAND (INPUT only) and nothing applies before the peer plays. The
## ProtocolValidator (04 s11.3) runs first and adds its strikes to the link; only an ACCEPTED verdict reaches
## `SimWorld.apply_command`. Replies COMMAND_RESULT for POSSESS / RELEASE / REQUEST_POSSESS / HANDOVER and for every rejection
## (04 s7 step 2); a placement rejection carries the `Build.Reject` in `detail`.
static func _command(s: ServerSession, p: ServerPeer, cmd: Command, seq: int, now_ms: int) -> void:
	var code: int = CommandResult.Code.ACCEPTED
	var detail: int = 0
	if p.watches():
		code = CommandResult.Code.REJECTED_NO_RIGHTS   # a watcher commands and possesses nothing (04 s13.3)
	elif p.link.state != ClientLink.State.PLAYING:
		code = CommandResult.Code.REJECTED_PHASE
	else:
		var v: ProtocolValidator = s.validator()
		code = v.check(cmd, p.link.slot, p.link.team, s.world().tick(), s.phase, p.link.direct_view)
		if v.strikes > 0:
			p.link.add_strike(v.strikes, now_ms)
		if code == CommandResult.Code.ACCEPTED:
			var res: CommandResult = s.world().apply_command(cmd)
			code = res.code
			detail = res.reject if code == CommandResult.Code.REJECTED_PLACEMENT else 0
			if code == CommandResult.Code.ACCEPTED:
				v.on_accepted(cmd, s.world().tick())
	s.stats.command(cmd.kind, code)
	if code == CommandResult.Code.ACCEPTED:
		s.commands_applied += 1
	else:
		s.commands_rejected += 1
	var possess_class: bool = cmd.kind == Command.Kind.POSSESS or cmd.kind == Command.Kind.RELEASE \
			or cmd.kind == Command.Kind.REQUEST_POSSESS or cmd.kind == Command.Kind.HANDOVER
	if possess_class or code != CommandResult.Code.ACCEPTED:
		p.link.send_command_result(seq, code, detail)


## Channel-1 traffic of peer `p`, then its slot's fresh PILOT_INPUT for `sim_tick` (the tick the next step produces).
static func pump_inputs(s: ServerSession, p: ServerPeer, sim_tick: int, now_ms: int) -> void:
	var playing: bool = p.link.state == ClientLink.State.PLAYING
	for b: PackedByteArray in p.link.take_inputs():
		if not playing or (p.watches() and b[0] != Protocol.PING and b[0] != Protocol.SNAPSHOT_ACK):
			continue                            # a watcher has no input
		if b[0] == Protocol.INPUT:
			if p.inputs.submit(b, sim_tick) >= 0:
				p.store.ack(p.inputs.ack_tick)
		elif b[0] == Protocol.SNAPSHOT_ACK and b.size() == SessionCodec.ACK_BYTES:
			if p.delayed == null:
				p.store.ack(b.decode_u32(1))
			else:
				p.delayed.ack(b.decode_u32(1))  # the backlog count only, never a delta base (A-203)
		elif b[0] == Protocol.PING and b.size() == SessionCodec.PING_BYTES:
			var at: int = sim_tick - 1 if p.delayed == null else s.spectators.delayed_tick()
			p.send(Protocol.CH_INPUT, SessionCodec.encode_pong(b.decode_u32(1), at, now_ms & 0xFFFFFFFF))
	var own: int = s.possessed_of(p.link.slot)
	if playing and own != EntityId.NULL_ID and s.phase == Protocol.SessionPhase.PLAYING:
		HandoffFlow.feed_pilot(s, p, sim_tick)
	var bad: int = s.validator().input_strikes(p.key, p.inputs)
	if bad > 0:
		p.link.add_strike(bad, now_ms)
