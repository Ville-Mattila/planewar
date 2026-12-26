class_name ReconnectFlow extends RefCounted
## The server half of 04 s5.5 / s5.7 (NET-20), one per ServerSession: the per-slot session id and reconnect secret
## (16 random bytes, rotated in every WELCOME and used once: the last confirmed one stays valid beside the pending one until
## the new connection sends LOADED, so a WELCOME lost with its link locks nobody out), the reconnect grace timer, the kick ban, the
## takeover of a seat whose old link is still up, and PLAYER_STATUS (0x8D) to every joined client on change. The sim side
## of a lost link is HandoffFlow.leave (05 C12) and the caretaker starts itself from `disconnect_tick` (05 s9); this class
## only asks for it at once on LEAVE(QUIT) (04 NQ5) and tells `on_takeover` whenever a bot takes a slot.

const NO_SLOT: int = -1
const NO_STATUS: int = -1                  ## no human has been seated in the slot
const NO_HOOK: int = -2                    ## the caretaker was not asked for at once
const ECONOMY_PROFILE: int = 2             ## SET_ADJUTANT.profile `adjutant_economy` (sim/MODULE.md, 04 V-ADJ)
const PROFILE_IDS: Array[StringName] = [&"adjutant_assist", &"adjutant_caretaker", &"adjutant_economy"]
const CARETAKER_ID: StringName = &"adjutant_caretaker"

var on_takeover: Callable = Callable()     ## (slot: int, at_once: bool): a bot has the slot (grace over, or LEAVE(QUIT))
var grace_ticks: int = 0
var status: PackedInt32Array = PackedInt32Array()       ## per slot: Protocol.PlayerStatus or NO_STATUS
var grace_until: PackedInt32Array = PackedInt32Array()  ## per slot: world tick the grace ends (DISCONNECTED_GRACE)
var statuses_sent: int = 0

var _ai: AiDriver
var _ids: PackedInt64Array = PackedInt64Array()
var _confirmed: Array[PackedByteArray] = []   # per slot: the last secret whose WELCOME the client is known to hold
var _pending: Array[PackedByteArray] = []     # per slot: the secret of the latest WELCOME, not yet confirmed by LOADED
var _ban_until: PackedInt64Array = PackedInt64Array()
var _sent_status: PackedInt32Array = PackedInt32Array()
var _sent_message: PackedInt32Array = PackedInt32Array()     # per slot: the sent status byte << 8 | flags
var _adjutant_prior: PackedInt32Array = PackedInt32Array()   # NO_HOOK, or the profile before the caretaker (-1 none)
var _crypto: Crypto = Crypto.new()


func _init(content: ContentSet, ai: AiDriver) -> void:
	_ai = ai
	grace_ticks = mini(roundi(content.match_rules.reconnect_grace_s * float(content.rules.tick_hz)), 0xFFFF)
	var n: int = ServerSession.SLOTS
	var e: int = status.resize(n) | grace_until.resize(n) | _ids.resize(n) | _ban_until.resize(n)
	e |= _sent_status.resize(n) | _sent_message.resize(n) | _adjutant_prior.resize(n)
	assert(e == OK)
	status.fill(NO_STATUS)
	_sent_status.fill(NO_STATUS)
	_adjutant_prior.fill(NO_HOOK)
	for _k: int in n:
		_confirmed.append(PackedByteArray())
		_pending.append(PackedByteArray())
	on_takeover = _caretaker


## The slot whose session id and a valid secret (confirmed or pending) `h` carries, else NO_SLOT. Constant-time compare.
func slot_of(h: HelloMsg) -> int:
	if h.session_id == 0:
		return NO_SLOT
	for slot: int in ServerSession.SLOTS:
		if _ids[slot] != h.session_id:
			continue
		var ok: bool = _same(_confirmed[slot], h.secret)
		ok = _same(_pending[slot], h.secret) or ok
		return slot if ok else NO_SLOT
	return NO_SLOT


static func _same(secret: PackedByteArray, offered: PackedByteArray) -> bool:
	if secret.is_empty() or offered.size() != secret.size():
		return false
	var diff: int = 0
	for k: int in secret.size():
		diff |= secret[k] ^ offered[k]
	return diff == 0


## A new pending secret for `slot` and its session id. `proven` is the secret the HELLO carried (empty for a token or a
## first join, which starts over with a new session id and no confirmed secret): a proven pending one becomes confirmed.
func issue(slot: int, proven: PackedByteArray) -> int:
	if proven.is_empty() or _ids[slot] == 0:
		_ids[slot] = (_crypto.generate_random_bytes(8).decode_s64(0) & 0x7FFFFFFFFFFFFFFF) | 1
		_confirmed[slot] = PackedByteArray()
	elif _same(_pending[slot], proven):
		_confirmed[slot] = _pending[slot]
	_pending[slot] = _crypto.generate_random_bytes(Protocol.SECRET_BYTES)
	return _ids[slot]


## Whether `slot`'s seat waits for its player: in grace, and that player has sent LOADED once. A seat lost before that
## has no secret its owner is known to hold, so it stays open to the next HELLO (A-194: tokenless sessions unchanged).
func held(slot: int) -> bool:
	return status[slot] == Protocol.PlayerStatus.DISCONNECTED_GRACE and not _confirmed[slot].is_empty()


## The pending secret: what the WELCOME being built carries.
func secret_of(slot: int) -> PackedByteArray:
	return _pending[slot]


## A kicked player may not come back for `LinkLimits.kick_ban_ms` (04 s11.3, server I6). The ban starts at the kick: a
## kicked link stays CLOSING for a while, and a HELLO in that window must not take its seat.
func banned(s: ServerSession, slot: int, now_ms: int) -> bool:
	if slot < 0 or slot >= ServerSession.SLOTS:
		return false
	for p: ServerPeer in s.peers():
		if not p.replaced and p.link.slot == slot and p.link.close_reason == ClientLink.CloseReason.KICKED \
				and now_ms >= _ban_until[slot]:
			_ban_until[slot] = now_ms + s.limits.kick_ban_ms
	return now_ms < _ban_until[slot]


## The human seat of `slot` for `p`, taking it from a connection that still holds it (the same player, proven by the
## secret or by a join token of the bound user): that link is closed without a disconnect, so its possession stays.
func seize(s: ServerSession, p: ServerPeer, slot: int) -> int:
	var i: int = s.seat_slot.find(slot)
	if i < 0:
		return ServerSession.NO_SEAT
	for old: ServerPeer in s.peers():
		if old != p and old.key == s.seat_key[i]:
			old.replaced = true
			p.reconnecting = true
			old.link.transport.close(old.link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
			old.link.on_transport_closed()
	s.seat_key[i] = p.key
	return i


## `p` sent LOADED: its player is connected (again).
func joined(s: ServerSession, p: ServerPeer) -> void:
	var slot: int = p.link.slot
	if not _pending[slot].is_empty():          # LOADED proves the WELCOME arrived: only its secret is left
		_confirmed[slot] = _pending[slot]
		_pending[slot] = PackedByteArray()
	var was: int = status[slot]
	var back: bool = p.reconnecting or was == Protocol.PlayerStatus.DISCONNECTED_GRACE \
			or was == Protocol.PlayerStatus.BOT_TAKEOVER or was == Protocol.PlayerStatus.LEFT
	if back:
		s.stats.reconnects[slot] += 1          # NET-35: a seat taken again, by secret, token or after LEFT
	status[slot] = Protocol.PlayerStatus.RECONNECTED if back else Protocol.PlayerStatus.CONNECTED
	grace_until[slot] = 0
	if _adjutant_prior[slot] != NO_HOOK:
		_restore_adjutant(s, slot)


## `p` is leaving the peer list (its HandoffFlow.leave has run). A replaced or never-welcomed connection changes nothing.
func gone(s: ServerSession, p: ServerPeer, now_ms: int) -> void:
	var slot: int = p.link.slot
	if p.replaced or slot < 0 or slot >= ServerSession.SLOTS or _ids[slot] == 0:
		return
	if p.link.close_reason == ClientLink.CloseReason.KICKED:
		_ban_until[slot] = maxi(_ban_until[slot], now_ms + s.limits.kick_ban_ms)
	if p.quit:
		_confirmed[slot] = PackedByteArray()
		_pending[slot] = PackedByteArray()
		status[slot] = Protocol.PlayerStatus.LEFT
		if s.tokens != null:
			s.tokens.confirm(slot)              # QUIT forfeits every credential of the seat (A-194)
		_take_over(slot, true)
	elif status[slot] != Protocol.PlayerStatus.DISCONNECTED_GRACE and status[slot] != Protocol.PlayerStatus.BOT_TAKEOVER:
		status[slot] = Protocol.PlayerStatus.DISCONNECTED_GRACE
		var ps: PlayerStateView = s.world().view().player_state(slot)
		var since: int = ps.disconnect_tick if ps != null and ps.disconnect_tick >= 0 else s.world().tick()
		grace_until[slot] = since + grace_ticks


## Once per tick after the world's messages: grace expiry, then PLAYER_STATUS to the joined peers for every change (the
## adjutant flags, elimination and TEAM_OUT are polled one slot per tick) and the whole table to a peer that just joined.
## A slot of a defeated team is told even when no human was ever seated in it (a bot's), as ELIMINATED_COMMANDER.
func update(s: ServerSession, t: int) -> void:
	for slot: int in ServerSession.SLOTS:
		var out: bool = _out(s, slot)
		if status[slot] == NO_STATUS and not out:
			continue
		if status[slot] == Protocol.PlayerStatus.DISCONNECTED_GRACE and t >= grace_until[slot]:
			status[slot] = Protocol.PlayerStatus.BOT_TAKEOVER
			_take_over(slot, false)
		if _sent_status[slot] == status[slot] and t % ServerSession.SLOTS != slot:
			continue
		var msg: PackedByteArray = message(s.world().view(), slot, t, out)
		var said: int = msg[2] << 8 | msg[5]        # ELIMINATED_COMMANDER changes the byte, not `status`
		if status[slot] != _sent_status[slot] or said != _sent_message[slot]:
			_sent_status[slot] = status[slot]
			_sent_message[slot] = said
			for p: ServerPeer in s.peers():
				if p.status_told and p.is_playing():
					p.send(Protocol.CH_CONTROL, msg)
					statuses_sent += 1
	for p: ServerPeer in s.peers():
		if p.status_told or not p.joined or not p.is_playing():
			continue
		p.status_told = true
		for slot: int in ServerSession.SLOTS:
			var out: bool = _out(s, slot)
			if status[slot] != NO_STATUS or out:
				p.send(Protocol.CH_CONTROL, message(s.world().view(), slot, t, out))
				statuses_sent += 1


## PLAYER_STATUS of `slot` as of tick `t`; `team_out` = its team is defeated and the match goes on (NET-70).
func message(view: SimView, slot: int, t: int, team_out: bool = false) -> PackedByteArray:
	var value: int = status[slot] if status[slot] != NO_STATUS else Protocol.PlayerStatus.ELIMINATED_COMMANDER
	var flags: int = Protocol.PSTATUS_TEAM_OUT if team_out else 0
	var ps: PlayerStateView = view.player_state(slot)
	if ps != null and not ps.unknown:
		if ps.adjutant_profile == ECONOMY_PROFILE:
			flags |= Protocol.PSTATUS_AUTO_ECONOMY
		if ps.adjutant_profile >= 0:
			flags |= Protocol.PSTATUS_ADJUTANT_ON
		if ps.eliminated and (value == Protocol.PlayerStatus.CONNECTED or value == Protocol.PlayerStatus.RECONNECTED):
			value = Protocol.PlayerStatus.ELIMINATED_COMMANDER
	if status[slot] == Protocol.PlayerStatus.BOT_TAKEOVER or status[slot] == Protocol.PlayerStatus.LEFT:
		flags |= Protocol.PSTATUS_ADJUTANT_ON
	var left: int = maxi(grace_until[slot] - t, 0) if value == Protocol.PlayerStatus.DISCONNECTED_GRACE else 0
	return PlayerStatusCodec.encode(slot, value, mini(left, 0xFFFF), flags)


# Whether `slot` plays for a team in TeamOut's mask.
func _out(s: ServerSession, slot: int) -> bool:
	if s.team_out.mask == 0 or not s.match_slots().has(slot):
		return false
	var ps: PlayerStateView = s.world().view().player_state(slot)
	return ps != null and not ps.unknown and s.team_out.has(ps.team)


func _take_over(slot: int, at_once: bool) -> void:
	if on_takeover.is_valid():
		on_takeover.call(slot, at_once)


## The default hook: a quitter's caretaker starts now (the grace one starts itself, 05 s9). No runner: nothing to do.
func _caretaker(slot: int, at_once: bool) -> void:
	var adj: Adjutant = _ai.adjutant()
	if at_once and adj != null:
		_adjutant_prior[slot] = adj.profile_of(slot)
		_ai.set_adjutant(slot, CARETAKER_ID, true, 0)


# The returning player gets the profile the slot ran before the caretaker was asked for (a system-set one included).
func _restore_adjutant(s: ServerSession, slot: int) -> void:
	var ps: PlayerStateView = s.world().view().player_state(slot)
	var prior: int = _adjutant_prior[slot]
	var on: bool = prior >= 0 and prior < PROFILE_IDS.size()
	var toggles: int = ps.adjutant_toggles if on and ps != null and not ps.unknown and ps.adjutant_profile == prior else 0
	_ai.set_adjutant(slot, PROFILE_IDS[prior] if on else CARETAKER_ID, on, toggles)
	_adjutant_prior[slot] = NO_HOOK
