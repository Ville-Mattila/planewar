class_name FuzzSeeds extends RefCounted
## Test helper (NET-23): for every message id of Protocol.CATALOGUE the valid packets the fuzz mutates, and the decoder of
## that id behind one call, `decode(id, bytes)`. The catalogue drives the sweeps, so a new id without seeds fails
## test_fuzz_server.gd. An id with no decoder yet (`NO_DECODER`) is still swept through ClientSession / ClientLink; when a task
## adds its decoder, give it seeds and a `decode` arm here and drop it from the list.

## Ids nothing parses beyond the transport gate yet (NET-21 / NET-26).
const NO_DECODER: PackedInt32Array = [Protocol.CHAT, Protocol.QUICK_PING, Protocol.SPECTATE_FOLLOW,
		Protocol.CHAT_RELAY, Protocol.ADMIN_NOTICE]
## Ids whose payload only the ServerIngress reads (size checked there; no codec of their own).
const INGRESS_ONLY: PackedInt32Array = [Protocol.LOADED, Protocol.SNAPSHOT_ACK, Protocol.PING, Protocol.INTEREST_HINT,
		Protocol.LEAVE, Protocol.REQUEST_KEYFRAME]

const ACCEPTED: int = 1
const REJECTED: int = 0
const DIRTY: int = -1                   ## rejected, yet something was written

var rig: SnapRig = SnapRig.new()
var full: Array[PackedByteArray] = []   ## SNAPSHOT FULL packets of `base_tick` (base 0)
var delta: Array[PackedByteArray] = []  ## SNAPSHOT packets delta-coded against `full`
var dec: SnapshotDecoder
var keyframes: KeyframeCodec = KeyframeCodec.new()
var inputs: InputBuffer = InputBuffer.new()
var _kf_dec: SnapshotDecoder
var _roster: Roster
var _events: Array[WireEvent] = []
var _shots: ShotBuffer = ShotBuffer.new()
var _team: TeamStateWire = TeamStateWire.new()
var _detail: TeamDetailWire = TeamDetailWire.new()
var _ack: PossessAck = PossessAck.new()
var _welcome: WelcomeInfo = WelcomeInfo.new()
var _out: PackedInt64Array = PackedInt64Array()
var _slots: PackedInt32Array = PackedInt32Array()
var _meta: Array[PackedByteArray] = []
var _kf: PackedByteArray = PackedByteArray()


func _init() -> void:
	rig.build(Vector3i(6, 6, 6), Vector3i(4, 3, 3), 2, 23)
	for i: int in rig.frame.count:
		if rig.kind[i] == SnapRig.Kind.STRUCTURE:
			rig.frame.set_barrel(i, 17 + i)
	var _p: bool = rig.roster.add(Roster.PROJECTILE_INDEX_MIN + 3, 2, SnapRig.DEF_BOMB, 1, 1)
	_p = rig.roster.add(1, 1, SnapRig.DEF_SHIP, 1, 1, "Ace é€")          # str8 tags reach the UTF-8 paths
	_p = rig.roster.add(2, 1, SnapRig.DEF_SHIP, 2, 2, "Überpilot-ää-öö")
	_snapshots()
	var all: PackedInt32Array = PackedInt32Array()
	for i: int in rig.frame.count:
		var _a: bool = all.push_back(i)
	var _k: bool = all.push_back(Roster.PROJECTILE_INDEX_MIN + 3)
	var _m: int = RosterCodec.encode_meta(rig.roster, all, _meta)
	_kf = keyframes.encode(rig.codec, BaselineStore.new(0), rig.tick, 3, Protocol.KeyframeScope.ALL, all)
	keyframes.forget()
	_kf_dec = _new_decoder()
	dec = _new_decoder()
	_replay_full()
	_roster = _fresh_roster()
	inputs.begin_epoch(5)


func _new_decoder() -> SnapshotDecoder:
	var d: SnapshotDecoder = rig.new_decoder(0)
	var _r: int = d.barrel_def.resize(4)          # by the scene's def ids (SnapRig.DEF_*)
	d.barrel_def[SnapRig.DEF_STRUCTURE] = 1
	return d


func _snapshots() -> void:
	var store: BaselineStore = BaselineStore.new(0)
	var a: PackedInt32Array = PackedInt32Array()
	var b: PackedInt32Array = PackedInt32Array()
	var c: PackedInt32Array = PackedInt32Array()
	rig.step()
	rig.lists(0, a, b, c)
	var _n: int = rig.codec.encode(store, rig.tick, a, b, c, PilotBlock.new(), full)
	store.ack(rig.tick)
	for _t: int in 6:
		rig.step()
	rig.lists(0, a, b, c)
	_n = rig.codec.encode(store, rig.tick, a, b, c, PilotBlock.new(), delta)


func _replay_full() -> void:
	dec.reset()
	for p: PackedByteArray in full:
		var _s: int = dec.decode(p)


func _fresh_roster() -> Roster:
	var r: Roster = Roster.new()
	var got: PackedInt32Array = PackedInt32Array()
	for p: PackedByteArray in _meta:
		var _n: int = RosterCodec.decode_meta(p, r, got)
	return r


## The valid packets of message `id` (at least one for every catalogue id; a bare id byte plus zeros without a codec).
func seeds(id: int) -> Array[PackedByteArray]:
	if Protocol.is_client_to_server(id):
		return _c2s(id)
	return _s2c(id)


func _c2s(id: int) -> Array[PackedByteArray]:
	match id:
		Protocol.HELLO:
			return [LinkRig.hello(0), LinkRig.hello(160)]
		Protocol.LOADED:
			return [SessionCodec.encode_loaded(LinkRig.hash32(0))]
		Protocol.COMMAND:
			return FuzzPackets.commands()
		Protocol.INPUT:
			return FuzzPackets.inputs()
		Protocol.SNAPSHOT_ACK:
			return [SessionCodec.encode_snapshot_ack(40, 2)]
		Protocol.PING:
			return [SessionCodec.encode_ping(1234)]
		Protocol.CHAT:
			return [LinkRig.chat()]
		Protocol.QUICK_PING:
			return [LinkRig.quick_ping()]
		Protocol.INTEREST_HINT:
			return [PackedByteArray([id, 2, 10, 0, 100, 0, 200, 0])]
		Protocol.LEAVE:
			return [PackedByteArray([id, 0])]
		Protocol.REQUEST_KEYFRAME:
			return [LinkRig.keyframe_request()]
		Protocol.SPECTATE_FOLLOW:
			return [PackedByteArray([id, 1, 0, 0, 0])]
		Protocol.DOCTRINE_PICK:
			return [LobbyState.encode_pick(0, false), LobbyState.encode_pick(2, true)]
		_:
			return [PackedByteArray([id, 0, 0])]


func _s2c(id: int) -> Array[PackedByteArray]:
	match id:
		Protocol.WELCOME:
			return [FuzzPackets.welcome()]
		Protocol.REFUSE:
			return [SessionCodec.encode_refuse(Protocol.RefuseReason.MATCH_FULL, 5, "full é")]
		Protocol.MATCH_STATE:
			return [SessionCodec.encode_match_state(Protocol.SessionPhase.PLAYING, 40, 0, 3)]
		Protocol.PONG:
			return [SessionCodec.encode_pong(10, 40, 1300)]
		Protocol.MATCH_END:
			var end: PackedByteArray = PackedByteArray([id, 1, Protocol.MatchEndReason.SURRENDER, 9, 0, 0, 0])
			var _r: int = end.resize(SessionCodec.MATCH_END_HEAD_BYTES + 2)    # no teams, no players
			var result: MatchResult = MatchResult.new()
			result.winner_team = 1
			result.structure_value = PackedInt32Array([100, 200])
			for slot: int in 2:
				var row: PlayerResult = PlayerResult.new()
				row.slot = slot
				row.medals = PackedByteArray([1, 2])
				var _e: int = row.pilot_time_s.resize(ScoreLedger.CLASS_COUNT)
				result.players.append(row)
			return [end, MatchEndMsg.encode(result, Protocol.MatchEndReason.SURRENDER, 2, PackedByteArray())]
		Protocol.SNAPSHOT:
			return full + delta
		Protocol.KEYFRAME:
			return [_kf]
		Protocol.ENTITY_META:
			return _meta.duplicate()
		Protocol.ROSTER_REMOVE:
			var rm: Array[PackedByteArray] = []
			var _n: int = RosterCodec.encode_remove(PackedInt32Array([0, 3, Roster.PROJECTILE_INDEX_MIN + 3]),
					PackedInt32Array([0, 1, 2]), rm)
			return rm
		Protocol.TEAM_STATE:
			return [FuzzPackets.team_state()]
		Protocol.EVENTS:
			return FuzzPackets.event_packets()
		Protocol.PROJECTILE_BATCH:
			return [FuzzPackets.batch()]
		Protocol.POSSESS_ACK:
			return [PossessCodec.encode_ack(FuzzPackets.possess_ack())]
		Protocol.RELEASED:
			return [PossessCodec.encode_released(EntityId.make(0, 1), 1, 40, Protocol.ReleaseReason.DEATH, Protocol.SLOT_NONE)]
		Protocol.COMMAND_RESULT:
			return [PossessCodec.encode_result(3, Protocol.ResultCode.ACCEPTED, 0),
					PossessCodec.encode_result(4, Protocol.ResultCode.REJECTED_PLACEMENT, 1)]
		Protocol.PLAYER_STATUS:
			return [PlayerStatusCodec.encode(3, Protocol.PlayerStatus.DISCONNECTED_GRACE, 900, 3)]
		Protocol.LOBBY_STATE:
			var lobby: LobbyState = LobbyState.new()
			lobby.revealed = true
			lobby.countdown_ticks = 40
			for s: int in LobbyState.SLOTS_MAX:
				lobby.add(s, s, s % 3)
			return [LobbyState.encode(lobby)]
		Protocol.TEAM_DETAIL:
			return FuzzPackets.team_detail_packets()
		_:
			var raw: PackedByteArray = PackedByteArray()
			var _s: int = raw.resize(mini(Protocol.max_bytes(id), 24))
			raw[0] = id
			return [raw]


## Feeds `b` to message `id`'s decoder: ACCEPTED, REJECTED (nothing written) or DIRTY. Stateful decoders are restored
## after an accept, so later mutations still reach their deep paths. Ids without a codec of their own answer REJECTED.
func decode(id: int, b: PackedByteArray) -> int:
	match id:
		Protocol.HELLO:
			return ACCEPTED if HelloMsg.decode(b) != null else REJECTED
		Protocol.COMMAND:
			return ACCEPTED if CommandCodec.decode_message(b) != null else REJECTED
		Protocol.INPUT:
			var got: int = inputs.submit(b, 41)
			var _p: PilotInput = inputs.take(41)
			return ACCEPTED if got >= 0 else REJECTED
		Protocol.SNAPSHOT:
			return _snapshot(b)
		Protocol.KEYFRAME:
			return _keyframe(b)
		Protocol.ENTITY_META, Protocol.ROSTER_REMOVE:
			return _roster_message(id, b)
		Protocol.EVENTS:
			_events.clear()
			var n: int = EventCodec.decode(b, _events)
			return ACCEPTED if n >= 0 else (REJECTED if _events.is_empty() else DIRTY)
		Protocol.PROJECTILE_BATCH:
			var n: int = ProjectileBatch.decode(b, _shots)
			return ACCEPTED if n >= 0 else (REJECTED if _shots.count == 0 else DIRTY)
		Protocol.TEAM_STATE:
			_team.tick = -7
			if TeamStateCodec.decode(b, _team):
				return ACCEPTED
			return REJECTED if _team.tick == -7 else DIRTY
		Protocol.WELCOME:
			_welcome.tick = -7
			if SessionCodec.decode_welcome(b, _welcome):
				return ACCEPTED
			return REJECTED if _welcome.tick == -7 else DIRTY
		Protocol.MATCH_END:
			var info: MatchEndInfo = MatchEndInfo.new()
			info.tick = -7
			if MatchEndCodec.decode(b, info):
				return ACCEPTED
			return REJECTED if info.tick == -7 else DIRTY
		Protocol.TEAM_DETAIL:
			_detail.tick = -7
			if TeamDetailCodec.decode(b, _detail):
				return ACCEPTED
			return REJECTED if _detail.tick == -7 else DIRTY
		Protocol.PLAYER_STATUS:
			var status: PackedInt32Array = PackedInt32Array()
			if PlayerStatusCodec.decode(b, status):
				return ACCEPTED
			return REJECTED if status.is_empty() else DIRTY
		Protocol.LOBBY_STATE:
			var lobby: LobbyState = LobbyState.new()
			lobby.countdown_ticks = -7
			if LobbyState.decode(b, lobby):
				return ACCEPTED
			return REJECTED if lobby.countdown_ticks == -7 and lobby.slot.is_empty() else DIRTY
		_:
			return _fields(id, b)


## The decoders that fill a PackedInt64Array (or a PossessAck).
func _fields(id: int, b: PackedByteArray) -> int:
	var ok: bool = false
	_out.clear()
	match id:
		Protocol.REFUSE:
			ok = SessionCodec.decode_refuse(b, _out)
		Protocol.MATCH_STATE:
			ok = SessionCodec.decode_match_state(b, _out)
		Protocol.PONG:
			ok = SessionCodec.decode_pong(b, _out)
		Protocol.DOCTRINE_PICK:
			ok = LobbyState.decode_pick(b, _out)
		Protocol.RELEASED:
			ok = PossessCodec.decode_released(b, _out)
		Protocol.COMMAND_RESULT:
			ok = PossessCodec.decode_result(b, _out)
		Protocol.POSSESS_ACK:
			_ack.entity = -7
			ok = PossessCodec.decode_ack(b, _ack)
			return ACCEPTED if ok else (REJECTED if _ack.entity == -7 else DIRTY)
	return ACCEPTED if ok else (REJECTED if _out.is_empty() else DIRTY)


func _snapshot(b: PackedByteArray) -> int:
	var applied: int = dec.records_applied
	var newest: int = dec.store.newest_tick
	var complete: int = dec.store.complete_tick
	if dec.decode(b) == SnapshotDecoder.Status.OK:
		_replay_full()
		return ACCEPTED
	var clean: bool = dec.records_applied == applied and dec.store.newest_tick == newest and dec.store.complete_tick == complete
	return REJECTED if clean else DIRTY


func _keyframe(b: PackedByteArray) -> int:
	var applied: int = _kf_dec.records_applied
	var newest: int = _kf_dec.store.newest_tick
	if keyframes.decode(b, _kf_dec) == KeyframeCodec.Status.OK:
		keyframes.forget()
		return ACCEPTED
	return REJECTED if _kf_dec.records_applied == applied and _kf_dec.store.newest_tick == newest else DIRTY


func _roster_message(id: int, b: PackedByteArray) -> int:
	_slots.clear()
	var count: int = _roster.count()
	var n: int = RosterCodec.decode_meta(b, _roster, _slots) if id == Protocol.ENTITY_META \
			else RosterCodec.decode_remove(b, _roster, _slots)
	if n >= 0:
		_roster = _fresh_roster()
		return ACCEPTED
	return REJECTED if _roster.count() == count and _slots.is_empty() else DIRTY


## One fuzz packet of message `id`: a mutated seed (NetFuzz), its id byte restored 7 times in 8 so the bytes reach the
## decoder; every 8th is random noise behind the id byte.
static func next(rng: RandomNumberGenerator, id: int, from: Array[PackedByteArray], i: int) -> PackedByteArray:
	var b: PackedByteArray
	if i % 8 == 7:
		var top: int = Protocol.max_bytes(id) + 4
		var n: int = rng.randi_range(1, top if i % 512 == 511 else mini(top, 64))
		b = PackedByteArray()
		var _r: int = b.resize(n)
		for k: int in n:
			b[k] = rng.randi() & 0xFF
		b[0] = id
		return b
	b = NetFuzz.mutate(rng, from[i % from.size()], 14)
	if not b.is_empty() and rng.randi() % 8 != 0:
		b[0] = id
	return b
