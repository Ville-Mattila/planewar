class_name ClientRoute extends RefCounted
## ClientSession's message routing (NET-20 split, no behaviour change): a gated server message goes through its total
## decoder into the session's state. One per session, holding only the routing scratch; the session is passed in (no reference cycle). `route` is `ClientSession.receive` after the
## catalogue gate, `replay_held` decodes the snapshot records whose ENTITY_META arrived.

var _scratch: PackedInt64Array = PackedInt64Array()
var _held_kf: PackedByteArray = PackedByteArray()      # a KEYFRAME waiting for its roster
var _ack: PossessAck = PossessAck.new()
var _ready_ticks: PackedInt32Array = PackedInt32Array()
var _ready_bytes: Array[PackedByteArray] = []


func route(s: ClientSession, id: int, b: PackedByteArray) -> void:
	if id == Protocol.WELCOME or id == Protocol.REFUSE or id == Protocol.MATCH_STATE or id == Protocol.MATCH_END \
			or id == Protocol.PONG:
		_on_session(s, id, b)
	elif s.state != ClientSession.State.LOADING and s.state != ClientSession.State.PLAYING:
		s.dropped += 1
	else:
		_on_world(s, id, b)


func _on_session(s: ClientSession, id: int, b: PackedByteArray) -> void:
	if id == Protocol.WELCOME:
		var again: bool = s.state == ClientSession.State.RECONNECTING
		if not (s.state == ClientSession.State.CONNECTING or again) or not SessionCodec.decode_welcome(b, s.welcome):
			_bad(s)
			return
		if again:
			s._reset_world()
		s.team = s.welcome.team
		s.decoder.store.team = s.team
		s._view.team_id = s.team
		s._view.slot_id = s.welcome.slot
		s._view.players.set_welcome(s.welcome)
		s.clock.reset()
		s._clock_tick = s.welcome.tick
		s._clock_new = s.welcome.tick
		s.clock.observe(s.welcome.tick, s.now_ms())
		for k: int in s.welcome.player_slot.size():
			s.prediction.set_doctrine(s.welcome.player_slot[k], s.welcome.player_doctrine[k])
		s._set_state(ClientSession.State.LOADING)
		if again and not s._map_hash.is_empty():
			s.mark_loaded(s._map_hash)            # the map is still loaded
	elif id == Protocol.REFUSE:
		if not SessionCodec.decode_refuse(b, _scratch):
			_bad(s)
			return
		s.refuse_reason = int(_scratch[0])
		s._set_state(ClientSession.State.ENDED)
	elif id == Protocol.MATCH_STATE:
		if not SessionCodec.decode_match_state(b, _scratch):
			_bad(s)
			return
		s.phase = int(_scratch[0])
	elif id == Protocol.MATCH_END:
		if not SessionCodec.decode_match_end_head(b, _scratch):
			_bad(s)
			return
		s.end_reason = int(_scratch[1])
		var info: MatchEndInfo = MatchEndInfo.new()
		if MatchEndCodec.decode(b, info):
			s.match_result = info               # set before ENDED is announced
		else:
			_bad(s)
		s._set_state(ClientSession.State.ENDED)
	elif SessionCodec.decode_pong(b, _scratch):
		if not s.clock.stalled(s.now_ms()):         # else it waited in our own queue: no round trip, no fresh tick
			s.clock.observe_rtt(s.now_ms() - float(_scratch[0]))
			s.clock.observe(int(_scratch[1]), s.now_ms())
	else:
		_bad(s)


func _on_world(s: ClientSession, id: int, b: PackedByteArray) -> void:
	if id == Protocol.SNAPSHOT:
		_on_snapshot(s, b)
	elif id == Protocol.ENTITY_META:
		if s.roster_sync.on_meta(b) < 0:
			_bad(s)
		_retry_keyframe(s)
	elif id == Protocol.ROSTER_REMOVE:
		if s.roster_sync.on_remove(b) < 0:
			_bad(s)
		else:
			for i: int in s.roster_sync.removed_slots:
				s._view.on_roster_remove(i)                                # NET-63: a removed wreck / ship ends its tow pairs
	elif id == Protocol.KEYFRAME:
		_on_keyframe(s, b)
	elif id == Protocol.LOBBY_STATE:
		if not s.lobby.apply(b, s.now_ms(), s._view.players, s.prediction):
			_bad(s)
	elif id == Protocol.TEAM_STATE or id == Protocol.TEAM_DETAIL or id == Protocol.PLAYER_STATUS:
		if not s._view.on_team_message(b, s._now_tick()):
			_bad(s)
	elif id == Protocol.EVENTS:
		_on_events(s, b)
	elif id == Protocol.PROJECTILE_BATCH:
		if s._view.shots.tracker.accept(b, s._now_tick()) < 0:
			_bad(s)
	elif id == Protocol.POSSESS_ACK or id == Protocol.RELEASED or id == Protocol.COMMAND_RESULT:
		_on_possession(s, id, b)
	else:
		s.dropped += 1                            # catalogue messages other lanes / tasks consume (NET-18, NET-39, ...)


func _on_possession(s: ClientSession, id: int, b: PackedByteArray) -> void:
	if id == Protocol.POSSESS_ACK and PossessCodec.decode_ack(b, _ack):
		s.prediction.on_possess_ack(_ack)
	elif id == Protocol.RELEASED and PossessCodec.decode_released(b, _scratch):
		s.prediction.on_released(int(_scratch[0]), int(_scratch[1]), int(_scratch[3]))
	elif id == Protocol.COMMAND_RESULT and PossessCodec.decode_result(b, _scratch):
		s.command_results.append(Vector3i(_scratch[0], _scratch[1], _scratch[2]))
		s.prediction.on_command_result(int(_scratch[0]), int(_scratch[1]))
	else:
		_bad(s)


func _on_snapshot(s: ClientSession, b: PackedByteArray) -> void:
	var st: int = s.decoder.decode(b)
	if st == SnapshotDecoder.Status.OK:
		s.snapshots_ok += 1
		s._clock_new = maxi(s._clock_new, b.decode_u32(1))
	elif st == SnapshotDecoder.Status.MISSING_ROSTER:
		s.held += 1
		s.roster_sync.hold(s._now_tick(), b.decode_u32(1), b, s.decoder.missing.duplicate())
	elif st == SnapshotDecoder.Status.MALFORMED:
		s.malformed += 1


func _on_keyframe(s: ClientSession, b: PackedByteArray) -> void:
	var st: int = s.keyframes.decode(b, s.decoder)
	if st == KeyframeCodec.Status.OK:
		_held_kf = PackedByteArray()
		s.keyframes_applied += 1                  # reliable channel: its arrival time is not a clock sample
	elif st == KeyframeCodec.Status.MISSING_ROSTER:
		_held_kf = b
	elif st == KeyframeCodec.Status.MALFORMED:
		s.malformed += 1


func _retry_keyframe(s: ClientSession) -> void:
	if not _held_kf.is_empty():
		var b: PackedByteArray = _held_kf
		_held_kf = PackedByteArray()
		_on_keyframe(s, b)


func _on_events(s: ClientSession, b: PackedByteArray) -> void:
	var start: int = s.events.size()
	if EventCodec.decode(b, s.events) < 0:
		_bad(s)
		return
	for k: int in range(start, s.events.size()):
		var e: WireEvent = s.events[k]
		if e.kind == Protocol.EventKind.POSSESSED:
			s._view.set_possessor(e.v[0], e.v[1])
		elif e.kind == Protocol.EventKind.RELEASED:
			s._view.set_possessor(e.v[0], NetSimView.NONE)
		elif e.kind == Protocol.EventKind.DOCKED:
			s._view.detail.on_docked(e.v[0], e.v[1])                       # NET-39: ship, pad
		elif e.kind == Protocol.EventKind.LAUNCHED:
			s._view.detail.on_launched(e.v[0], e.v[1])
		elif e.kind == Protocol.EventKind.TETHERED:
			s._view.on_tow(e.v[0], e.v[1], true, e.tick)                  # NET-63: wreck, ship (0xFFFF = ship not in the roster)
		elif e.kind == Protocol.EventKind.UNTETHERED:
			s._view.on_tow(e.v[0], e.v[1], false, e.tick)
		elif e.kind == Protocol.EventKind.WRECK_SALVAGED or e.kind == Protocol.EventKind.DEATH:
			s._view.on_tow(e.v[0], NetTow.NONE, false, e.tick)            # delivery / expiry ends a tow without UNTETHERED
		elif e.kind == Protocol.EventKind.HIT and e.v[4] != 0:           # NET-67: part 0 = from no projectile
			var _h: bool = s._view.shots.tracker.remove_hit(e.v[1], e.v[2], e.tick)   # attacker, seed
		if e.kind == Protocol.EventKind.DEATH or e.kind == Protocol.EventKind.LAUNCHED or e.kind == Protocol.EventKind.TETHERED:
			s.prediction.on_event(e)                                      # NET-18: dead hold, docked hold, the A-165 latch


## Held snapshot records whose ENTITY_META arrived (RosterSync), decoded in arrival order.
func replay_held(s: ClientSession) -> void:
	var n: int = s.roster_sync.take_ready(_ready_ticks, _ready_bytes)
	for k: int in n:
		_on_snapshot(s, _ready_bytes[k])
	_ready_ticks.clear()
	_ready_bytes.clear()


func _bad(s: ClientSession) -> void:
	s.malformed += 1
