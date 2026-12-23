class_name HandoffFlow extends RefCounted
## The server side of the 04 s5.4 / s5.5 hand-off flows (NET-19; R0 C2-08, B.11 A-61): one per ServerSession. The sim's
## ControlMachine decides every transition; this class turns its POSSESSED / RELEASED events into the slot's possession
## and epoch, and into the two channel-3 messages of the pilot concerned:
##   POSSESS_ACK (0x89): the possession's epoch and the entity's state at the end of the tick. Sent when a joined peer's
##     slot possesses a unit under an epoch this connection was not acknowledged yet, so a possession taken before the
##     join KEYFRAME (or kept over a new connection) is acknowledged after that KEYFRAME, never before it.
##   RELEASED (0x8A): every end of an acknowledged possession, with the ControlMachine.ReleaseReason and, for HANDOVER,
##     the new pilot. Its tick is the last one flown under the epoch (hand-over: RELEASED T, the new POSSESS_ACK T + 1).
## Order per peer and tick: ENTITY_META / KEYFRAME block, RELEASED, POSSESS_ACK, EVENTS, ROSTER_REMOVE.
## Silent pilot (05 C13 / C14): the sim owns the decay and LINK_BRIDGE, so only a fresh input reaches it (`feed_pilot`).
## Disconnect (05 C12): `leave` marks the player gone in the sim before its next step; `rejoin` undoes it.

const NO_ORDER: int = 255                   ## POSSESS_ACK.saved_order_kind without a saved order (as TEAM_DETAIL head_kind, 04 s3.7)
const NOT_ACKED: int = -1                   ## ServerPeer.acked_epoch before the connection's first POSSESS_ACK

var acks_sent: int = 0
var released_sent: int = 0
var _ack: PossessAck = PossessAck.new()
var _to: PackedInt32Array = PackedInt32Array()          # ServerPeer.key of each queued RELEASED
var _released: Array[PackedByteArray] = []


## The tick's drained events, in sim order: keeps ServerSession.possessed / epoch (+1, u16, per POSSESSED), restarts the
## pilot's InputBuffer on a new epoch and queues the RELEASED messages for `send`.
func track(s: ServerSession, events: Array[SimEvent]) -> void:
	for e: SimEvent in events:
		if e.b < 0 or e.b >= ServerSession.SLOTS:
			continue
		if e.kind == SimEvent.Kind.POSSESSED:
			s.possessed[e.b] = e.a
			s.epoch[e.b] = (s.epoch[e.b] + 1) & 0xFFFF
			var p: ServerPeer = s.peer_of_slot(e.b)
			if p != null:
				p.inputs.begin_epoch(s.epoch[e.b])
		elif e.kind == SimEvent.Kind.RELEASED and s.possessed[e.b] == e.a:
			s.possessed[e.b] = EntityId.NULL_ID
			_queue_released(s, e)


func _queue_released(s: ServerSession, e: SimEvent) -> void:
	var p: ServerPeer = s.peer_of_slot(e.b)
	if p == null or p.acked_epoch != s.epoch[e.b] or e.extra.is_empty():
		return                                  # no connection, or it never heard of this possession
	var reason: int = e.extra[0]
	var to: int = e.extra[1] if reason == ControlMachine.ReleaseReason.HANDOVER and e.extra.size() > 1 else Protocol.SLOT_NONE
	var _a: bool = _to.push_back(p.key)
	_released.append(PossessCodec.encode_released(e.a, p.acked_epoch, last_flown_tick(e.tick, reason), reason, to))


## The last tick the pilot flew when the sim released it in tick `t`: a death (step 9) and a match end (step 10) come
## after the tick was flown, every other release (steps 1 and 3) before it.
static func last_flown_tick(t: int, reason: int) -> int:
	var flown: bool = reason == ControlMachine.ReleaseReason.DEATH or reason == ControlMachine.ReleaseReason.MATCH
	return t if flown else t - 1


## The tick's RELEASED and POSSESS_ACK of every joined peer; call between ServerFeed.send_world and ServerFeed.route.
func send(s: ServerSession, t: int) -> void:
	for p: ServerPeer in s.peers():
		if not (p.joined and p.is_playing()):
			continue
		for k: int in _to.size():
			if _to[k] == p.key:
				p.send(Protocol.CH_EVENTS, _released[k])
				released_sent += 1
		var own: int = s.possessed_of(p.link.slot)
		var ep: int = s.epoch_of(p.link.slot)
		if own != EntityId.NULL_ID and p.acked_epoch != ep and fill_ack(s.world(), own, ep, t, _ack):
			p.send(Protocol.CH_EVENTS, PossessCodec.encode_ack(_ack))
			p.acked_epoch = ep
			acks_sent += 1
	_to.clear()
	_released.clear()


## `out` = the POSSESS_ACK of live entity `id` at the end of tick `t`; false when it is not alive. fuel_s rounds up: 0
## means an empty tank (Prediction zeroes the thrust on it).
static func fill_ack(world: SimWorld, id: int, epoch: int, t: int, out: PossessAck) -> bool:
	var st: EntityStore = world.store()
	if not st.alive(id):
		return false
	var s: int = EntityId.slot(id)
	var view: SimView = world.view()
	var head: OrderSpec = view.order_head(id)
	out.entity = id
	out.epoch = epoch
	out.tick = t
	out.p = st.pos[s]
	out.v = st.vel[s]
	out.rot = PredictCorrect.wire_quat(st.fwd[s], st.up[s])
	out.fuel_s = ceili(st.fuel[s])
	out.ammo = view.ammo(id)
	out.bombs = view.bombs(id)
	out.rockets = view.rockets(id)
	out.hp = roundi(st.hp[s])
	out.saved_order_kind = head.kind if head != null else NO_ORDER
	return true


## The possessing pilot's PILOT_INPUT for `sim_tick`, only when its INPUT arrived: a missing one leaves the slot silent,
## and ControlMachine C13 decays the last input for DECAY_TICKS ticks, then flies LINK_BRIDGE (one decay, R0 A-61).
static func feed_pilot(s: ServerSession, p: ServerPeer, sim_tick: int) -> void:
	var input: PilotInput = p.inputs.take(sim_tick)
	if p.inputs.miss_run == 0:
		var _r: CommandResult = s.world().apply_command(Command.pilot(p.link.slot, sim_tick, input))


## C12: the connection of `p` is gone. The sim releases its unit (SAFETY, RELEASED(DISCONNECT)) in its next step.
static func leave(s: ServerSession, p: ServerPeer) -> void:
	if not p.replaced and not p.spectating:     # NET-20: a reconnect took the seat over; a spectator has no player
		s.world().remove_player(p.link.slot)


## A connection took the seat of a player the sim holds as disconnected: connected again, same team, kind and doctrine.
static func rejoin(s: ServerSession, p: ServerPeer) -> void:
	var ps: PlayerStateView = s.world().view().player_state(p.link.slot)
	if ps != null and not ps.unknown and not ps.connected:
		s.world().add_player(p.link.slot, ps.team, ps.doctrine, ps.kind)
