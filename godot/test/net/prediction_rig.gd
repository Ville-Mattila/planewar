class_name PredictionRig extends RefCounted
## NET-18 test helper: a ServerRig (real ServerSession, FrameFiller, SnapshotCodec, LocalTransport with a FaultModel)
## with one ClientSession whose Prediction flies a possessed ship. POSSESS_ACK / RELEASED are NET-19's to send; the rig
## stands in for it: once the server reports the possession it sends the POSSESS_ACK the server would (the world state
## at the end of the current tick, the slot's epoch) on channel 3 through the same faulty transport. `fly` feeds the
## client's pilot input each tick (as presentation would), records the server truth per tick, and the tests read
## `prediction` counters and errors.

var w: SimWorld
var rig: ServerRig
var cs: ClientSession
var unit: int = 0
var truth: PackedVector3Array = PackedVector3Array()   ## server position at the end of tick t, index t - base
var base: int = 0
var first: PackedVector3Array = PackedVector3Array()   ## the client's first prediction of tick t, index t - base
var _seen: int = -1


func _init(world: SimWorld, model: FaultModel = null) -> void:
	w = world
	rig = ServerRig.new(w, WorldTestKit.content(), null, model)
	cs = rig.add_client(0, 0)
	cs.prediction.stats.record_errors = true


## Joins, then runs `warm` ticks so the clock, RTT and input lead settle; true when PLAYING.
func join(warm: int = 90) -> bool:
	var _n: int = rig.join_all(40)
	rig.step(warm)
	return cs.state == ClientSession.State.PLAYING


## COMMAND(POSSESS) from the client, then the stand-in POSSESS_ACK once the server took it; steps until the client
## predicts (or `max_steps`). True on PREDICTING. `pose` (optional) runs on the server world right before the ACK is taken.
func possess(id: int, max_steps: int = 40, pose: Callable = Callable()) -> bool:
	unit = id
	cs.send_command(Command.possess(0, id))
	var acked: bool = false
	for _i: int in max_steps:
		rig.step()
		_note_truth()
		if not acked and rig.session.possessed_of(0) == id:
			if pose.is_valid():
				pose.call()
			send_ack()
			acked = true
		if cs.prediction.state == Prediction.State.PREDICTING:
			return true
	return false


## The POSSESS_ACK NET-19 will send: entity, epoch, the state at the end of the server's current tick.
func send_ack(epoch_delta: int = 0) -> void:
	var a: PossessAck = PossessAck.new()
	var s: int = EntityId.slot(unit)
	var st: EntityStore = w.store()
	a.entity = unit
	a.epoch = (rig.session.epoch_of(0) + epoch_delta) & 0xFFFF
	a.tick = w.tick()
	a.p = st.pos[s]
	a.v = st.vel[s]
	a.rot = PredictCorrect.wire_quat(st.fwd[s], st.up[s])
	a.fuel_s = 100
	a.hp = 100
	send(PossessCodec.encode_ack(a))


func send_released(reason: int, epoch: int = -1) -> void:
	var e: int = rig.session.epoch_of(0) if epoch < 0 else epoch
	send(PossessCodec.encode_released(unit, e, w.tick(), reason, Protocol.SLOT_NONE))


func send(bytes: PackedByteArray) -> void:
	rig.server.send(rig.session.peer_of_slot(0).link.conn, Protocol.CH_EVENTS, bytes, true)


## One tick: the client's pilot input, then one server tick and one client tick.
func fly(input: PilotInput) -> void:
	cs.set_pilot_input(input)
	rig.step()
	_note_truth()
	_note_first()


func _note_first() -> void:
	var p: Prediction = cs.prediction
	if not p.flying() or truth.is_empty():
		return
	var _r: int = first.resize(maxi(first.size(), p.newest - base + 1))
	for t: int in range(maxi(_seen + 1, p.newest - 8), p.newest + 1):
		if t >= base and p.ring.has(t):
			first[t - base] = p.ring.p[t & PredictRing.MASK]
	_seen = p.newest

func _note_truth() -> void:
	if truth.is_empty():
		base = w.tick()
	while base + truth.size() <= w.tick():
		var _p: bool = truth.push_back(w.store().pos[EntityId.slot(unit)] if unit != 0 else Vector3.ZERO)


## Error of the client's predicted state at tick `t` against the server truth (-1.0 when either side lacks it).
func truth_error(t: int, scratch: ShipState) -> float:
	if t < base or t >= base + truth.size() or not cs.prediction.state_at(t, scratch):
		return -1.0
	return scratch.p.distance_to(truth[t - base])


## |first prediction - server truth| for every tick both exist after `from_tick` (the client's view when it first
## predicted a tick, before any reconciliation), m.
func first_errors(from_tick: int) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	for t: int in range(maxi(from_tick, base), base + mini(truth.size(), first.size())):
		if first[t - base] != Vector3.ZERO:
			var _a: bool = out.push_back(first[t - base].distance_to(truth[t - base]))
	return out


## The p-th percentile (0..1) of `xs`.
static func pct(xs: PackedFloat32Array, p: float) -> float:
	if xs.is_empty():
		return 0.0
	var s: PackedFloat32Array = xs.duplicate()
	s.sort()
	return s[clampi(floori(p * float(s.size() - 1) + 0.5), 0, s.size() - 1)]


## A full-stick input pattern for tick `k` of a flight: thrust held, pitch / roll / yaw swept through full deflection.
static func stick(k: int) -> PilotInput:
	var i: PilotInput = PilotInput.new()
	i.thrust = 0.8
	var ph: int = floori(float(k) / 45.0) % 4
	i.pitch = 1.0 if ph == 0 else (-0.6 if ph == 2 else 0.2)
	i.roll = 1.0 if ph == 1 else (-1.0 if ph == 3 else 0.0)
	i.yaw = sin(float(k) * 0.07)
	return i
