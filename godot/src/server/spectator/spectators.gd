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
var force_delay: bool = false               ## a pvp_* match: every spectator is delayed, whatever the token says (A-206)
var cap_bytes: int = 0                      ## match_rules `spectator_buffer_kb` (kB) in bytes
var _ticks: PackedInt32Array = PackedInt32Array()   ## ring: the world tick of the last delay_ticks + 1 session ticks
var _session_ticks: int = 0
var _world_tick: int = 0


func _init(content: ContentSet) -> void:
	max_count = content.match_rules.spectators_max
	delay_ticks = content.match_rules.spectator_delay_ticks
	cap_bytes = content.match_rules.spectator_buffer_kb * 1000


## WELCOME or REFUSE for a SPECTATOR HELLO that passed the version, content and phase checks. `w` carries the map,
## players[] and clock fields; slot, team, tick and credentials are set here.
func admit(s: ServerSession, p: ServerPeer, h: HelloMsg, w: WelcomeInfo, now_ms: int) -> void:
	var claims: JoinToken = null
	var reason: int = -1
	_burn_forfeited(s)                          # a kick or a quit of this very tick counts
	if s.tokens != null:
		var r: JoinTokenVerifier.Outcome = s.tokens.check(h.token, s.tokens.now_s())
		if r != JoinTokenVerifier.Outcome.OK:
			var name: String = JoinTokenVerifier.Outcome.find_key(r)
			Log.warn(&"server", "HELLO refused: join token %s" % name)
			reason = JoinTokenVerifier.refuse_reason(r)
		elif s.tokens.claims.role != Protocol.Role.SPECTATOR or s.tokens.claims.slot != JoinToken.SPECTATOR_SLOT:
			Log.warn(&"server", "HELLO refused: not a spectator join token")
			reason = Protocol.RefuseReason.TOKEN_INVALID
		else:
			claims = s.tokens.claims
	var nonce: PackedByteArray = claims.nonce if claims != null else PackedByteArray()
	var old: ServerPeer = null if nonce.is_empty() else _with_nonce(s, p, nonce)
	if reason < 0 and live(s, old) >= max_count:
		reason = Protocol.RefuseReason.MATCH_FULL
	if reason >= 0:
		s.refused += 1
		p.link.refuse(reason, Protocol.PROTOCOL_VERSION, "", now_ms)
		return
	var live_view: bool = claims != null and not force_delay and (claims.flags & JoinToken.Flag.DELAYED) == 0
	var delay: int = 0 if live_view else delay_ticks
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
		p.delayed = DelayedTransport.new(p.link.transport, delay, cap_bytes)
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
	watch(p)
	p.link.start_playing()


## The all-seeing view of `p`'s interest and audience (also a defeated team's player, NET-70). Visibility only: the
## link's team, BaselineStore and records are untouched.
static func watch(p: ServerPeer) -> void:
	p.interest.spectator = true
	p.interest.team = -1                    # "no team" to every Interest.visible call, the keyframe's and refresh's too
	p.interest.c_cap = Roster.CAPACITY
	p.audience.all_seeing = true
	p.audience.near = p.interest            # shots of tier A / B shooters only (A-202 (3a))


## A spectator link is being dropped: a quitter or a kicked one forfeits its token (04 s5.7, s11.3).
func gone(s: ServerSession, p: ServerPeer) -> void:
	if s.tokens != null and (p.quit or p.link.close_reason == ClientLink.CloseReason.KICKED):
		s.tokens.burn(p.nonce)


## The world tick a delayed stream is at: what was live `delay_ticks` session ticks ago. It keeps running after the
## world stops, so neither PONG nor WELCOME shows a match end early.
func delayed_tick() -> int:
	if _session_ticks <= delay_ticks:
		return 0
	return _ticks[_session_ticks % _ticks.size()]


## Once per session tick, before anything is sent: releases every delay buffer. A link with more than the cap released
## and not acknowledged cannot keep up and is closed, on every transport (A-203; a WebSocket has its own close too).
func advance(s: ServerSession) -> void:
	_world_tick = s.world().tick()
	if _ticks.size() != delay_ticks + 1:
		var _r: int = _ticks.resize(delay_ticks + 1)
		_session_ticks = 0
	_ticks[_session_ticks % _ticks.size()] = _world_tick
	_session_ticks += 1
	_burn_forfeited(s)
	for p: ServerPeer in s.peers():
		if p.delayed == null or p.link.is_closed():
			continue
		p.delayed.advance()
		if p.delayed.paused and not p.pause_logged:
			p.pause_logged = true
			Log.error(&"server", "spectator delay buffer past twice its cap: snapshots paused")
		if p.delayed.unacked_bytes() > p.delayed.cap_bytes:
			Log.warn(&"server", "spectator link cannot keep up: closed")
			p.link.transport.close(p.link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
			p.link.on_transport_closed()


## A spectator's control message: only the SPECTATE_FOLLOW camera hint is read here (INTEREST_HINT and LEAVE are
## ServerIngress's, like a player's); everything else is not a spectator's to send.
static func is_own_control(id: int) -> bool:
	return id == Protocol.INTEREST_HINT or id == Protocol.LEAVE or id == Protocol.SPECTATE_FOLLOW


static func follow(p: ServerPeer, b: PackedByteArray) -> void:
	if p.watches() and b.size() == FOLLOW_BYTES:
		p.follow_id = b.decode_u32(1)


## The entity slot `p` follows this tick, InterestClient.NONE for a free camera or an entity that is gone.
static func follow_slot(p: ServerPeer, it: Interest) -> int:
	if p.follow_id == EntityId.NULL_ID or EntityId.is_projectile(p.follow_id):
		return InterestClient.NONE
	var slot: int = EntityId.slot(p.follow_id)
	return slot if it.present(slot) and it.gen[slot] == EntityId.gen(p.follow_id) else InterestClient.NONE


# A-205: the nonce of a kicked or quitting link is burnt when it happens, not when the link is dropped.
func _burn_forfeited(s: ServerSession) -> void:
	if s.tokens == null:
		return
	for p: ServerPeer in s.peers():
		if p.spectating and (p.quit or p.link.close_reason == ClientLink.CloseReason.KICKED):
			s.tokens.burn(p.nonce)


func _with_nonce(s: ServerSession, p: ServerPeer, nonce: PackedByteArray) -> ServerPeer:
	for q: ServerPeer in s.peers():
		if q != p and q.spectating and not q.replaced and q.nonce == nonce:
			return q
	return null
