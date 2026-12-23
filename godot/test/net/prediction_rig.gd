class_name PredictionRig extends RefCounted
## NET-18 test helper: a ServerRig (real ServerSession, FrameFiller, SnapshotCodec, LocalTransport with a FaultModel)
## with one ClientSession whose Prediction flies a possessed ship. POSSESS_ACK / RELEASED are the server's own
## (HandoffFlow, NET-19). `fly` feeds the client's pilot input each tick (as presentation would), records the server
## truth per tick, and the tests read `prediction` counters and errors. `inject_*` forge out-of-date messages only.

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


## COMMAND(POSSESS) from the client; steps until the server's POSSESS_ACK makes it predict (or `max_steps`). True on
## PREDICTING. `pose` (optional) holds the ship on the server world before every step until the possession is applied.
func possess(id: int, max_steps: int = 40, pose: Callable = Callable()) -> bool:
	unit = id
	var _seq: int = cs.send_command(Command.possess(0, id))
	for _i: int in max_steps:
		if pose.is_valid() and rig.session.possessed_of(0) != id:
			pose.call()
		rig.step()
		_note_truth()
		if cs.prediction.state == Prediction.State.PREDICTING:
			return true
	return false


## A forged POSSESS_ACK of the current unit with the slot's epoch + `epoch_delta` (a stale one when negative).
func inject_ack(epoch_delta: int) -> void:
	var a: PossessAck = PossessAck.new()
	assert(HandoffFlow.fill_ack(w, unit, (rig.session.epoch_of(0) + epoch_delta) & 0xFFFF, w.tick(), a))
	send(PossessCodec.encode_ack(a))


func inject_released(reason: int, epoch: int) -> void:
	send(PossessCodec.encode_released(unit, epoch, w.tick(), reason, Protocol.SLOT_NONE))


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
