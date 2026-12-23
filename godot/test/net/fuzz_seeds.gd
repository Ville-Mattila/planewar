class_name FuzzSeeds extends RefCounted
## Test helper (NET-23): for every message id of Protocol.CATALOGUE the valid packets the fuzz mutates, and the decoder of
## that id behind one call, `decode(id, bytes)`. The catalogue drives the sweeps, so a new id without seeds fails
## fuzz_test.gd. An id with no decoder yet (`NO_DECODER`) is still swept through ClientSession / ClientLink; when a task
## adds its decoder, give it seeds and a `decode` arm here and drop it from the list.

## Ids nothing parses beyond the transport gate yet (NET-21 / NET-22 / NET-26 / NET-39).
const NO_DECODER: PackedInt32Array = [Protocol.CHAT, Protocol.QUICK_PING, Protocol.SPECTATE_FOLLOW,
		Protocol.DOCTRINE_PICK, Protocol.CHAT_RELAY, Protocol.PLAYER_STATUS, Protocol.ADMIN_NOTICE, Protocol.TEAM_DETAIL,
		Protocol.LOBBY_STATE]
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
			return commands()
		Protocol.INPUT:
			return _inputs()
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
		_:
			return [PackedByteArray([id, 0, 0])]


func _s2c(id: int) -> Array[PackedByteArray]:
	match id:
		Protocol.WELCOME:
			return [welcome()]
		Protocol.REFUSE:
			return [SessionCodec.encode_refuse(Protocol.RefuseReason.MATCH_FULL, 5, "full é")]
		Protocol.MATCH_STATE:
			return [SessionCodec.encode_match_state(Protocol.SessionPhase.PLAYING, 40, 0, 3)]
		Protocol.PONG:
			return [SessionCodec.encode_pong(10, 40, 1300)]
		Protocol.MATCH_END:
			var end: PackedByteArray = PackedByteArray([id, 1, Protocol.MatchEndReason.SURRENDER, 9, 0, 0, 0])
			var _r: int = end.resize(SessionCodec.MATCH_END_HEAD_BYTES + 4)
			return [end]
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
			return [_team_state()]
		Protocol.EVENTS:
			return _event_packets()
		Protocol.PROJECTILE_BATCH:
			return [_batch()]
		Protocol.POSSESS_ACK:
			return [PossessCodec.encode_ack(_possess_ack())]
		Protocol.RELEASED:
			return [PossessCodec.encode_released(EntityId.make(0, 1), 1, 40, Protocol.ReleaseReason.DEATH, Protocol.SLOT_NONE)]
		Protocol.COMMAND_RESULT:
			return [PossessCodec.encode_result(3, Protocol.ResultCode.ACCEPTED, 0),
					PossessCodec.encode_result(4, Protocol.ResultCode.REJECTED_PLACEMENT, 1)]
		_:
			var raw: PackedByteArray = PackedByteArray()
			var _s: int = raw.resize(mini(Protocol.max_bytes(id), 24))
			raw[0] = id
			return [raw]


## WELCOME for team 0, the team the seed SNAPSHOT / KEYFRAME packets are encoded for (own-team records carry ai_tag).
static func welcome() -> PackedByteArray:
	var w: WelcomeInfo = LinkRig.welcome()
	w.team = 0
	return SessionCodec.encode_welcome(w)


## A COMMAND of every wire kind (PILOT_INPUT never travels as one).
func commands() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var q: int = Codec.quantize_pos(Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS + 50.0))
	for kind: int in CommandCodec.KIND_COUNT:
		if kind == Command.Kind.PILOT_INPUT:
			continue
		var w: PackedByteArray = PackedByteArray()
		match kind:
			Command.Kind.ORDER:
				var _r: int = w.resize(CommandCodec.order_wire_size(2, 2, false))
				w[3] = 2
				w.encode_u32(4, EntityId.make(2, 1))
				w.encode_u32(8, EntityId.make(3, 1))
				w[16] = 2
				w.encode_u64(17, q)
				w.encode_u64(25, q)
			Command.Kind.SET_RALLY:
				var _r: int = w.resize(CommandCodec.SET_RALLY_WIRE_BYTES)
				w.encode_u64(0, q)
			Command.Kind.TOGGLE_AUTO_REPLENISH:
				w = PackedByteArray([1, 0, 1, 2])
			_:
				for n: int in CommandCodec.DEBUG_SPAWN_BYTES + 1:
					var probe: PackedByteArray = PackedByteArray()
					var _r: int = probe.resize(n)
					if CommandCodec.decode_payload(kind, 1, probe) != null:
						w = probe
						break
		var head: PackedByteArray = PackedByteArray()
		var _h: int = head.resize(CommandCodec.HEADER_BYTES)
		head[0] = Protocol.COMMAND
		head.encode_u16(CommandCodec.OFF_SEQ, out.size() + 1)
		head[CommandCodec.OFF_KIND] = kind
		head.encode_u32(CommandCodec.OFF_TARGET, EntityId.make(2, 1))
		head.encode_u16(CommandCodec.OFF_LEN, w.size())
		head.append_array(w)
		out.append(head)
	return out


func _inputs() -> Array[PackedByteArray]:
	var ins: Array[PilotInput] = [PilotInput.new(), PilotInput.new(), PilotInput.new()]
	ins[1].thrust = 1.0
	ins[2].pitch = -0.5
	return [InputCodec.encode(5, 40, 38, ins, 3), InputCodec.encode(5, 43, 40, ins, 1)]


func _team_state() -> PackedByteArray:
	var w: TeamStateWire = TeamStateWire.new()
	w.tick = 40
	w.ore = 500
	w.flags = 5
	w.add_member(0, 3, 4)
	w.add_member(2, 1, 0)
	return TeamStateCodec.encode(w)


func _possess_ack() -> PossessAck:
	var a: PossessAck = PossessAck.new()
	a.entity = EntityId.make(0, 1)
	a.epoch = 1
	a.tick = 40
	a.p = Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS + 300.0)
	a.v = Vector3(50.0, 0.0, 0.0)
	a.fuel_s = 200
	a.hp = 100
	return a


## One EVENTS packet per four kinds, every kind once.
func _event_packets() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var vals: PackedInt32Array = PackedInt32Array([1, 2, 1, 1, 1, 1, 1])
	var q: int = Codec.quantize_pos(Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS))
	var buf: PackedByteArray = PackedByteArray()
	var at: int = 0
	var n: int = 0
	for kind: int in EventCodec.KIND_COUNT:
		if not EventCodec.is_valid_kind(kind):
			continue
		if n == 0:
			var _r: int = buf.resize(128)
			at = EventCodec.write_header(buf, 40)
		at = EventCodec.write_event(buf, at, kind, vals, q)
		n += 1
		buf[5] = n
		if n == 4 or kind == EventCodec.KIND_COUNT - 1:
			out.append(buf.slice(0, at))
			n = 0
	return out


func _batch() -> PackedByteArray:
	var shots: ShotBuffer = ShotBuffer.new()
	shots.add_q(1, 0, 7, 3, -3)
	shots.add_q(2, 1, 8, -100, 100, 40)
	return ProjectileBatch.encode(40, shots, PackedInt32Array([1, 2]), 0, 2)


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
		Protocol.MATCH_END:
			ok = SessionCodec.decode_match_end_head(b, _out)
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
