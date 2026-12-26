class_name ServerFeed extends RefCounted
## Steps 5-6 of ServerSession.tick() (04 s7; NET-15): the world -> wire half. `prepare` fills the SnapshotFrame (FrameFiller,
## the SimView adapter), runs SnapshotCodec.prepare_tick once, Interest.begin_tick once and harvests the tick's straight-line
## shots. Per playing peer: `assign` (interest tiers, roster joins with their ENTITY_META, the keyframe trigger), then
## `send_world` (KEYFRAME block or SNAPSHOT, TEAM_STATE), then `route` for all peers (EVENTS, PROJECTILE_BATCH, then the
## tick's ROSTER_REMOVEs). Channel-3 order per peer and tick: ENTITY_META -> KEYFRAME -> TEAM_DETAIL(FULL) (scope ALL
## only; R0 B.19 A-101) -> POSSESSED for new roster entries -> EVENTS -> ROSTER_REMOVE, so an event never names an index the
## client lacks and a removal trails the last event about it. No SNAPSHOT goes to a peer in its keyframe's tick.

const TEAM_STATE_PERIOD: int = 15           ## 2 Hz TEAM_STATE, staggered by slot (04 s7 step 6)
const DETAIL_PLAYER_BYTES: int = 11         ## TEAM_DETAIL players[]: slot u8, score_pilot u32, score_commander u32, early u16
const DETAIL_HEAD_BYTES: int = 12           ## id, tick u32, flags u8, six section counts u8
const EARLY_NONE: int = 0xFFFF

## Sub-timings of the last tick in microseconds (perf notes, NET-35): fill, prepare_tick, begin_tick, shots, assign sum.
const PART_FILL: int = 0
const PART_PREPARE: int = 1
const PART_BEGIN: int = 2
const PART_SHOTS: int = 3
const PART_ASSIGN: int = 4
const PART_COUNT: int = 5

var codec: SnapshotCodec
var part_us: PackedInt64Array = PackedInt64Array()
var interest: Interest = Interest.new()
var router: EventRouter = EventRouter.new()
var filler: FrameFiller
var detail: TeamDetailFeed                  ## TEAM_DETAIL per peer (NET-20 wiring of NET-39)
var shots: ShotHarvest = ShotHarvest.new()
var keyframe_codec: KeyframeCodec = KeyframeCodec.new()
var tick_hz: int = 30
var _out: Array[PackedByteArray] = []
var _auds: Array[EventAudience] = []
var _team_wire: TeamStateWire = TeamStateWire.new()
var _evbuf: PackedByteArray = PackedByteArray()
var _shots_pending: bool = false


func _init(content: ContentSet, defs: NetDefs = null) -> void:
	codec = SnapshotCodec.new(content.rules.gravity, content.rules.tick_hz)
	filler = FrameFiller.new(content, defs)
	detail = TeamDetailFeed.new(filler.defs)
	tick_hz = content.rules.tick_hz
	var _r: int = _evbuf.resize(Protocol.MAX_UNRELIABLE_BYTES)
	var _p: int = part_us.resize(PART_COUNT)


## Once per tick after SimWorld.step and drain_events: frame, shared quantisation cache, interest buckets, shots.
func prepare(world: SimWorld, t: int, events: Array[SimEvent]) -> void:
	var t0: int = Time.get_ticks_usec()
	filler.fill(world, t)
	filler.mark_under_fire(events)
	var t1: int = Time.get_ticks_usec()
	codec.prepare_tick(filler.frame)
	var t2: int = Time.get_ticks_usec()
	interest.begin_tick(filler.frame, codec)
	var t3: int = Time.get_ticks_usec()
	shots.harvest(world, t)
	var t4: int = Time.get_ticks_usec()
	part_us[PART_FILL] = t1 - t0
	part_us[PART_PREPARE] = t2 - t1
	part_us[PART_BEGIN] = t3 - t2
	part_us[PART_SHOTS] = t4 - t3
	part_us[PART_ASSIGN] = 0


## Interest for peer `p` (possessing `own_id`, 0 = none): tiers, roster joins into the peer's Roster, and their
## ENTITY_META; on a keyframe trigger META for every record's index instead (R0 B.19 A-101).
func assign(p: ServerPeer, t: int, own_id: int) -> void:
	var t0: int = Time.get_ticks_usec()
	_assign(p, t, own_id)
	part_us[PART_ASSIGN] += Time.get_ticks_usec() - t0


func _assign(p: ServerPeer, t: int, own_id: int) -> void:
	var cl: InterestClient = p.interest
	p.governor.apply(cl, p.audience)            # before the join gate, which reads c_period (net/governor wiring)
	if p.delayed != null:
		p.audience.resend_shots = false         # the delayed stream is reliable: no duplicate (A-202 (3b))
	# Before its join KEYFRAME a peer has no interest state at all: nothing is assigned, held or sent until its first C
	# tick (<= C_PERIOD ticks after LOADED), where a fresh InterestClient lists the whole interest set and the KEYFRAME
	# block (META for exactly those indices, KEYFRAME, TEAM_DETAIL(FULL)) opens its channel 3 (S4).
	if not p.joined and posmod(t + cl.key, maxi(cl.c_period, 1)) != 0:
		p.kf_scope = KeyframePolicy.NONE
		return
	var own: int = EntityId.slot(own_id) if own_id != EntityId.NULL_ID else InterestClient.NONE
	cl.possessed = own if own >= 0 and interest.present(own) and interest.gen[own] == EntityId.gen(own_id) else InterestClient.NONE
	p.audience.possessed_slot = cl.possessed
	# A defeated team's player gets the all-seeing view on a tier-C tick (NET-70), where the whole world enters its roster.
	if p.team_out and not cl.spectator and posmod(t + cl.key, maxi(cl.c_period, 1)) == 0:
		Spectators.watch(p)
		p.keyframes.start(t)
		p.team_out_due = p.joined              # a member back after the defeat gets an ordinary join KEYFRAME
	if p.watches():
		cl.follow = Spectators.follow_slot(p, interest)
	interest.assign(cl)
	var r: Roster = filler.roster
	for s: int in cl.added:
		var _a: bool = p.roster.add(s, interest.gen[s], r.def_of(s), r.owner_of(s), r.team_of(s), r.tag_of(s))
	if cl.b_tick:
		p.audience.set_cells(cl.cells)
	p.kf_scope = _poll_keyframe(p, t)
	if p.kf_scope != KeyframePolicy.NONE:
		p.kf_indices.clear()
		for s: int in interest.all_ids:
			if cl.in_roster(s) and interest.visible(s, cl.team):
				var _k: bool = p.kf_indices.push_back(s)
	var fresh: PackedInt32Array = _fresh_of(p)
	if not fresh.is_empty():
		_out.clear()
		var _m: int = RosterCodec.encode_meta(p.roster, fresh, _out)
		p.send_all(Protocol.CH_EVENTS, _out)


# While a delayed link is paused nothing is acked, so the stale rule is held; it resumes with a KEYFRAME(ALL) (A-202 (5)).
func _poll_keyframe(p: ServerPeer, t: int) -> int:
	if p.delayed != null and p.delayed.paused:
		return KeyframePolicy.NONE
	if p.delayed != null and p.delayed.take_resume():
		var _r: bool = p.keyframes.request(Protocol.KeyframeRequest.RESUME, t)
	return p.keyframes.poll(p.store, t)


## The roster indices whose ENTITY_META went out this tick: the keyframe's records, else the interest joins.
func _fresh_of(p: ServerPeer) -> PackedInt32Array:
	return p.kf_indices if p.kf_scope != KeyframePolicy.NONE else p.interest.added


## The peer's world message of tick `t`: the KEYFRAME block (KEYFRAME, TEAM_DETAIL(FULL) for scope ALL, MATCH_STATE at
## join) or the SNAPSHOT (tiers + rolling refresh + pilot block); then POSSESSED for this tick's new roster entries and
## the staggered TEAM_STATE. `slots` = the match's player slots (TEAM_DETAIL players).
func send_world(p: ServerPeer, world: SimWorld, t: int, own_id: int, slots: PackedInt32Array) -> void:
	if p.kf_scope != KeyframePolicy.NONE:
		_send_keyframe(p, world, t, slots)
	elif p.joined:
		_send_snapshot(p, world, t, own_id)
	if not p.joined:
		return                                  # pre-join (or a refused join KEYFRAME): nothing on any channel
	var fresh: PackedInt32Array = _fresh_of(p)
	if not fresh.is_empty():
		_send_possessed(p, world, t, fresh)
	if not p.watches() and p.playing_since != t and t % TEAM_STATE_PERIOD == p.link.slot % TEAM_STATE_PERIOD:
		p.send(Protocol.CH_SNAPSHOT, team_state_bytes(world.view(), p.link.team, t))   # the join tick's left in the keyframe block
	if p.kf_scope == KeyframePolicy.NONE and TeamDetailFeed.due(p.link.team, t):
		detail.send(p, world, t, slots, false)


func _send_keyframe(p: ServerPeer, world: SimWorld, t: int, slots: PackedInt32Array) -> void:
	var msg: PackedByteArray = keyframe_codec.encode(codec, p.store, t, p.keyframes.seq, p.kf_scope, p.kf_indices)
	if msg.is_empty():
		Log.error(&"server", "KEYFRAME encode refused (records %d)" % p.kf_indices.size())
		return
	p.send(Protocol.CH_EVENTS, msg)
	if p.team_out_due:                          # no desync: the view opens to every team
		p.team_out_due = false
		p.team_out_keyframes += 1
	elif p.joined:                              # after the join a KEYFRAME means the client's state is reset
		ServerLog.event(Log.Level.WARN, &"keyframe_reset", {"conn": p.link.conn, "slot": p.link.slot, "scope": p.kf_scope})
	_self_ack(p, t)
	p.keyframes_sent += 1
	p.refresh.note_full(p.kf_indices, t)
	if p.kf_scope == Protocol.KeyframeScope.ALL:
		detail.send(p, world, t, slots, true)
	if not p.joined:
		p.joined = true
		p.playing_since = t
		if not p.watches():                     # TEAM_STATE names no team: a watcher gets none
			p.send(Protocol.CH_SNAPSHOT, team_state_bytes(world.view(), p.link.team, t))   # R0 B.19 A-101: before MATCH_STATE
		p.send(Protocol.CH_CONTROL, SessionCodec.encode_match_state(Protocol.SessionPhase.PLAYING, t, 0, 0))


func _send_snapshot(p: ServerPeer, world: SimWorld, t: int, own_id: int) -> void:
	var cl: InterestClient = p.interest
	# A joined link is never sent a SNAPSHOT against nothing (K7): a tick with no base sends none.
	if (p.delayed != null and not p.delayed.snapshot_due()) or p.store.base_for(t) == 0:
		p.due_b = p.due_b or cl.b_tick          # sent on the next snapshot tick
		p.due_c = p.due_c or cl.c_tick
		return
	cl.live_c(interest, p.c_live)
	var b: PackedInt32Array = cl.b
	var c: PackedInt32Array = cl.c
	if p.due_b and not cl.b_tick:
		cl.live_b(interest, p.b_live)
		b = p.b_live
	if p.due_c and not cl.c_tick:
		c = p.c_live
	p.due_b = false
	p.due_c = false
	var _n: int = p.refresh.pick(p.c_live, t, p.refresh_out)
	var pilot: PilotBlock = null
	if own_id != EntityId.NULL_ID and filler.pilot_block(world, own_id, p.pilot):
		pilot = p.pilot
	_out.clear()
	var _k: int = codec.encode(p.store, t, cl.a, b, c, pilot, _out, p.refresh_out)
	p.send_all(Protocol.CH_SNAPSHOT, _out)
	_self_ack(p, t)
	p.snapshot_ticks += 1


# A delayed stream is reliable and ordered and its acks come 10 s late: what was queued counts as held by the client.
func _self_ack(p: ServerPeer, t: int) -> void:
	if p.delayed != null:
		p.store.ack(t)


## POSSESSED (EVENTS) for the possessed units among this tick's new roster entries: the client learns a possessor from
## the event, and the sim's event fired before the entry joined this client's roster.
func _send_possessed(p: ServerPeer, world: SimWorld, t: int, fresh: PackedInt32Array) -> void:
	var view: SimView = world.view()
	var at: int = EventCodec.write_header(_evbuf, t)
	var n: int = 0
	for s: int in fresh:
		var id: int = filler.id_at(s)
		var who: int = view.possessor(id) if id != EntityId.NULL_ID and not EntityId.is_projectile(id) else -1
		if who < 0:
			continue
		var next: int = EventCodec.write_event(_evbuf, at, Protocol.EventKind.POSSESSED, PackedInt32Array([s, who]), 0)
		if next < 0 or n >= EventCodec.COUNT_MAX:
			break
		at = next
		n += 1
	if n > 0:
		_evbuf[EventCodec.HEADER_BYTES - 1] = n
		p.send(Protocol.CH_EVENTS, _evbuf.slice(0, at))


## EVENTS and PROJECTILE_BATCH for every joined peer, then each peer's ROSTER_REMOVEs of the tick.
func route(peers: Array[ServerPeer], t: int, events: Array[SimEvent]) -> void:
	_auds.clear()
	for p: ServerPeer in peers:
		if p.joined and p.is_playing():
			_auds.append(p.audience)
	if not events.is_empty():
		router.route(t, events, _auds)
	if shots.buffer.count > 0 or _shots_pending:
		router.route_shots(t, shots.buffer, _auds)
		_shots_pending = shots.buffer.count > 0
	for p: ServerPeer in peers:
		if not (p.joined and p.is_playing()):
			continue
		p.send_all(Protocol.CH_EVENTS, p.audience.outbox)
		p.send_all(Protocol.CH_SNAPSHOT, p.audience.shot_out)
		p.audience.clear_out()
		_remove(p)


func _remove(p: ServerPeer) -> void:
	var cl: InterestClient = p.interest
	if cl.removed.is_empty():
		return
	for k: int in cl.removed.size():
		var _r: bool = p.roster.remove(cl.removed[k], cl.removed_reason[k])
	_out.clear()
	var _n: int = RosterCodec.encode_remove(cl.removed, cl.removed_reason, _out)
	p.send_all(Protocol.CH_EVENTS, _out)


## TEAM_STATE (0x85) of team `team` at tick `t` (04 s2.3).
func team_state_bytes(view: SimView, team: int, t: int) -> PackedByteArray:
	var ts: TeamStateView = view.team_state(team)
	var w: TeamStateWire = _team_wire
	w.tick = maxi(t, 1)
	w.ore = ts.ore
	w.ice = ts.ice
	w.ore_cap = ts.ore_cap
	w.ice_cap = ts.ice_cap
	w.power_supply = roundi(ts.power_supply)
	w.power_demand = roundi(ts.power_demand)
	w.unit_cap = ts.unit_cap
	w.structure_cap = ts.structure_cap
	w.flags = ts.flags & TeamStateCodec.FLAGS_MASK
	w.member_slot.clear()
	w.member_units.clear()
	w.member_structures.clear()
	for m: int in ts.members:
		var ps: PlayerStateView = view.player_state(m)
		w.add_member(m, ps.unit_count, ps.structure_count)
	return TeamStateCodec.encode(w)


## Deprecated (NET-20: TeamDetailFeed sends all six sections): the players-only FULL message (every match slot's score;
## early-share spend unknown = 0xFFFF) and empty factory / order / pad / supply / field sections. The change-tracked
## encoder of those sections is NET-39's; this message fixes the order and the FULL flag the client keys on.
static func team_detail_full(view: SimView, t: int, slots: PackedInt32Array) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(DETAIL_HEAD_BYTES + DETAIL_PLAYER_BYTES * slots.size())
	b[0] = Protocol.TEAM_DETAIL
	b.encode_u32(1, t)
	b[5] = Protocol.TEAM_DETAIL_FULL
	b[11] = slots.size()
	var at: int = DETAIL_HEAD_BYTES
	for s: int in slots:
		var sc: Vector2i = view.player_score(s)
		b[at] = s & 0xFF
		b.encode_u32(at + 1, clampi(sc.x, 0, 0x7FFFFFFF))
		b.encode_u32(at + 5, clampi(sc.y, 0, 0x7FFFFFFF))
		b.encode_u16(at + 9, EARLY_NONE)
		at += DETAIL_PLAYER_BYTES
	return b
