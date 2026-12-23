class_name Spectators extends RefCounted
## The spectator role of one ServerSession (NET-26; 04 s13.3, s11.1; R0 A-194): admission (token role and `delayed` flag,
## the `spectators_max` cap, WELCOME with slot 255), the join, camera hints and the delay buffers. A spectator has no
## seat, no player, no session secret: it sees the whole world, never possesses, and its link's only control messages are
## INTEREST_HINT, SPECTATE_FOLLOW and LEAVE. Its token's nonce is pending until that link's LOADED; until then the same
## token replaces the link. A tokenless session (dev, listen) always delays.

const TEAM: int = 255                       ## WELCOME.team and the interest / audience team: nobody's
const FOLLOW_BYTES: int = 5                 ## SPECTATE_FOLLOW: id, entity u32 (0 = free camera)

var max_count: int = 0                      ## match_rules / MatchConfig `spectators_max`
var delay_ticks: int = 0                    ## match_rules / MatchConfig `spectator_delay_ticks`
var seated_users: Array[PackedByteArray] = []   ## the allocation's players (16-byte UUIDs): they may not spectate
var _ticks: PackedInt32Array = PackedInt32Array()   ## ring: the world tick of the last delay_ticks + 1 session ticks
var _session_ticks: int = 0
var _world_tick: int = 0


func _init(content: ContentSet) -> void:
	max_count = content.match_rules.spectators_max
	delay_ticks = content.match_rules.spectator_delay_ticks


## WELCOME or REFUSE for a SPECTATOR HELLO that passed the version, content and phase checks. `w` carries the map,
## players[] and clock fields; slot, team, tick and credentials are set here.
func admit(s: ServerSession, p: ServerPeer, h: HelloMsg, w: WelcomeInfo, now_ms: int) -> void:
	var claims: JoinToken = null
	var reason: int = -1
	if s.tokens != null:
		var r: JoinTokenVerifier.Outcome = s.tokens.check(h.token, s.tokens.now_s())
		if r != JoinTokenVerifier.Outcome.OK:
			var name: String = JoinTokenVerifier.Outcome.find_key(r)
			Log.warn(&"server", "HELLO refused: join token %s" % name)
			reason = JoinTokenVerifier.refuse_reason(r)
		elif s.tokens.claims.role != Protocol.Role.SPECTATOR or s.tokens.claims.slot != JoinToken.SPECTATOR_SLOT:
			Log.warn(&"server", "HELLO refused: not a spectator join token")
			reason = Protocol.RefuseReason.TOKEN_INVALID
		elif seated_users.has(s.tokens.claims.user_id) or s.tokens.holds_seat(s.tokens.claims.user_id):
			Log.warn(&"server", "HELLO refused: spectator token of a seated player")
			reason = Protocol.RefuseReason.TOKEN_INVALID    # a player would see the whole map of its own match
		else:
			claims = s.tokens.claims
	var nonce: PackedByteArray = claims.nonce if claims != null else PackedByteArray()
	var old: ServerPeer = null if nonce.is_empty() else _with_nonce(s, p, nonce)
	if reason < 0 and old != null and old.link.close_reason == ClientLink.CloseReason.KICKED:
		reason = Protocol.RefuseReason.RATE_LIMIT             # the kicked link is still closing; `gone` burns the token
	if reason < 0 and live(s, old) >= max_count:
		reason = Protocol.RefuseReason.MATCH_FULL
	if reason >= 0:
		s.refused += 1
		p.link.refuse(reason, Protocol.PROTOCOL_VERSION, "", now_ms)
		return
	var delay: int = delay_ticks if claims == null or (claims.flags & JoinToken.Flag.DELAYED) != 0 else 0
	w.slot = Protocol.SLOT_SPECTATOR
	w.team = TEAM
	w.session_id = 0
	var _r: int = w.secret.resize(Protocol.SECRET_BYTES)
	w.secret.fill(0)
	if delay > 0:
		w.tick = delayed_tick()
	if not p.link.accept(w, now_ms):
		return
	p.spectating = true
	p.nonce = nonce
	if delay > 0:
		p.delayed = DelayedTransport.new(p.link.transport, delay)
		p.link.transport = p.delayed
	if claims != null:
		s.tokens.commit(claims)
	if old != null:
		old.replaced = true
		old.link.transport.close(old.link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
		old.link.on_transport_closed()


## Spectator links that count against the cap, `except` left out.
func live(s: ServerSession, except: ServerPeer = null) -> int:
	var n: int = 0
	for q: ServerPeer in s.peers():
		if q != except and q.spectating and not q.replaced and q.link.state < ClientLink.State.CLOSING:
			n += 1
	return n


## The spectator sent LOADED: its token is burnt and its view starts, the whole world at every roster entry.
func join(s: ServerSession, p: ServerPeer, tick: int) -> void:
	if s.tokens != null:
		s.tokens.burn(p.nonce)
	p.begin_play(p.link.slot, p.link.team, tick)
	p.interest.spectator = true
	p.interest.team = -1                    # "no team" to every Interest.visible call, the keyframe's and refresh's too
	p.interest.c_cap = Roster.CAPACITY
	p.audience.all_seeing = true
	p.link.start_playing()


## A spectator link is being dropped: a quitter or a kicked one forfeits its token (04 s5.7, s11.3).
func gone(s: ServerSession, p: ServerPeer) -> void:
	if s.tokens != null and (p.quit or p.link.close_reason == ClientLink.CloseReason.KICKED):
		s.tokens.burn(p.nonce)


## The world tick a delayed stream is at: what was live `delay_ticks` session ticks ago. It keeps running after the
## world stops, so neither PONG nor WELCOME shows a match end early.
func delayed_tick() -> int:
	if _session_ticks <= delay_ticks:
		return maxi(_world_tick - delay_ticks, 0)
	return _ticks[_session_ticks % _ticks.size()]


## Once per session tick, before anything is sent: releases every delay buffer; an overflowed one closes its link.
func advance(s: ServerSession) -> void:
	_world_tick = s.world().tick()
	if _ticks.size() != delay_ticks + 1:
		var _r: int = _ticks.resize(delay_ticks + 1)
		_session_ticks = 0
	_ticks[_session_ticks % _ticks.size()] = _world_tick
	_session_ticks += 1
	for p: ServerPeer in s.peers():
		if p.delayed == null or p.link.is_closed():
			continue
		p.delayed.advance()
		if p.delayed.overflowed:
			Log.warn(&"server", "spectator delay buffer full: link closed")
			p.link.transport.close(p.link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
			p.link.on_transport_closed()


## A spectator's control message: only the SPECTATE_FOLLOW camera hint is read here (INTEREST_HINT and LEAVE are
## ServerIngress's, like a player's); everything else is not a spectator's to send.
static func is_own_control(id: int) -> bool:
	return id == Protocol.INTEREST_HINT or id == Protocol.LEAVE or id == Protocol.SPECTATE_FOLLOW


static func follow(p: ServerPeer, b: PackedByteArray) -> void:
	if p.spectating and b.size() == FOLLOW_BYTES:
		p.follow_id = b.decode_u32(1)


## The entity slot `p` follows this tick, InterestClient.NONE for a free camera or an entity that is gone.
static func follow_slot(p: ServerPeer, it: Interest) -> int:
	if p.follow_id == EntityId.NULL_ID or EntityId.is_projectile(p.follow_id):
		return InterestClient.NONE
	var slot: int = EntityId.slot(p.follow_id)
	return slot if it.present(slot) and it.gen[slot] == EntityId.gen(p.follow_id) else InterestClient.NONE


func _with_nonce(s: ServerSession, p: ServerPeer, nonce: PackedByteArray) -> ServerPeer:
	for q: ServerPeer in s.peers():
		if q != p and q.spectating and not q.replaced and q.nonce == nonce:
			return q
	return null
