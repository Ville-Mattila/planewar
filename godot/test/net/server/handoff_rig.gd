class_name HandoffRig extends RefCounted
## NET-19 test helper: a ServerRig (real ServerSession, LocalTransport, FaultModel) whose clients' channel-3 hand-off
## traffic about one unit is logged in arrival order: "POSSESS_ACK", "RELEASED <reason>" (the 0x8A message), "KEYFRAME",
## "TEAM_DETAIL" and "EVENT <kind>[ <reason>]" for the possession, death, wreck and LINK_WEAK events. Per server tick it
## keeps the unit's true pose, the overlay flown and the input kinematics read. `pilots[k]` = client k's stick: a
## PilotInput held until replaced, or null (no fresh input: the client repeats its last one under the A-44 mask).

const LOGGED: PackedInt32Array = [Protocol.EventKind.POSSESSED, Protocol.EventKind.RELEASED, Protocol.EventKind.DEATH,
	Protocol.EventKind.WRECK_SPAWNED, Protocol.EventKind.CEILING_RELEASE, Protocol.EventKind.HANDOVER,
	Protocol.EventKind.POSSESS_REQUESTED]

var w: SimWorld
var rig: ServerRig
var unit: int = 0
var log: Array[PackedStringArray] = []              ## per client, since the last `clear_log`
var acks: Array[PossessAck] = []                    ## every POSSESS_ACK received, any client
var ack_to: PackedInt32Array = PackedInt32Array()   ## the client of each ack
var released: Array[PackedInt64Array] = []          ## every RELEASED: [entity, epoch, tick, reason, new_possessor]
var events: Array[SimEvent] = []                    ## every sim event since the last `clear_log`
var pilots: Array[PilotInput] = []
var pos_at: Dictionary[int, Vector3] = {}           ## server truth at the end of tick t
var vel_at: Dictionary[int, Vector3] = {}
var overlay_at: Dictionary[int, int] = {}
var input_at: Dictionary[int, PilotInput] = {}
var min_agl: float = INF                            ## lowest height of the unit above the terrain since `clear_log`
var _wire: Array[WireEvent] = []


func _init(world: SimWorld, slots: PackedInt32Array, teams: PackedInt32Array, model: FaultModel = null) -> void:
	w = world
	rig = ServerRig.new(w, WorldTestKit.content(), null, model)
	for k: int in slots.size():
		add_client(slots[k], teams[k])


func add_client(slot: int, team: int, seat: bool = true) -> ClientSession:
	var k: int = rig.clients.size()
	var cs: ClientSession = rig.add_client(slot, team, seat)
	log.append(PackedStringArray())
	pilots.append(null)
	var _c: int = rig.endpoints[k].packet.connect(_on_packet.bind(k))
	return cs


func clear_log() -> void:
	for k: int in log.size():
		log[k] = PackedStringArray()
	acks.clear()
	ack_to.clear()
	released.clear()
	events.clear()
	min_agl = INF


func _on_packet(_conn: int, channel: int, b: PackedByteArray, k: int) -> void:
	if channel != Protocol.CH_EVENTS or b.is_empty():
		return
	var line: String = ""
	if b[0] == Protocol.POSSESS_ACK:
		var a: PossessAck = PossessAck.new()
		line = "POSSESS_ACK" if PossessCodec.decode_ack(b, a) else "BAD ACK"
		acks.append(a)
		var _p: bool = ack_to.push_back(k)
	elif b[0] == Protocol.RELEASED:
		var r: PackedInt64Array = PackedInt64Array()
		line = "RELEASED %s" % _reason(r[3]) if PossessCodec.decode_released(b, r) else "BAD RELEASED"
		released.append(r)
	elif b[0] == Protocol.KEYFRAME:
		line = "KEYFRAME"
	elif b[0] == Protocol.TEAM_DETAIL:
		line = "TEAM_DETAIL"
	elif b[0] == Protocol.EVENTS:
		_on_events(b, k)
	if line != "":
		var _l: bool = log[k].push_back(line)


func _on_events(b: PackedByteArray, k: int) -> void:
	_wire.clear()
	if EventCodec.decode(b, _wire) < 0:
		var _b: bool = log[k].push_back("BAD EVENTS")
	for e: WireEvent in _wire:
		var line: String = ""
		if LOGGED.has(e.kind):
			line = "EVENT %s" % String(Protocol.EventKind.keys()[e.kind])
			if e.kind == Protocol.EventKind.RELEASED:
				line += " " + _reason(e.v[2])
			elif e.kind == Protocol.EventKind.HANDOVER:
				line += " %d->%d" % [e.v[1], e.v[2]]
		elif e.kind == Protocol.EventKind.ALERT and e.v[0] == AlertKind.Kind.LINK_WEAK:
			line = "EVENT LINK_WEAK"
		if line != "":
			var _l: bool = log[k].push_back(line)


static func _reason(r: int) -> String:
	return String(Protocol.ReleaseReason.keys()[r])


## `n` server ticks with every client's stick, recording the unit's truth of each.
func step(n: int = 1) -> void:
	for _i: int in n:
		for k: int in rig.clients.size():
			if pilots[k] != null and rig.frozen[k] == 0:
				rig.clients[k].set_pilot_input(pilots[k])
		rig.step()
		events.append_array(rig.session.last_events)
		_record()


func _record() -> void:
	if unit == 0 or not w.view().alive(unit):
		return
	var t: int = w.tick()
	var s: int = EntityId.slot(unit)
	pos_at[t] = w.store().pos[s]
	vel_at[t] = w.store().vel[s]
	overlay_at[t] = w.store().overlay[s]
	input_at[t] = OverlayKit.entity_input(w, unit)
	min_agl = minf(min_agl, OverlayKit.agl(w, unit))


## Joins every client and lets the clocks and input leads settle.
func join(warm: int = 90) -> bool:
	var _n: int = rig.join_all(60)
	step(warm)
	for cs: ClientSession in rig.clients:
		if cs.state != ClientSession.State.PLAYING:
			return false
	return true


func client_state(k: int) -> int:
	return rig.clients[k].prediction.state


## Steps until client k's Prediction is in `state`; the ticks taken, -1 after `n`.
func until(k: int, state: int, n: int) -> int:
	for i: int in n:
		if client_state(k) == state:
			return i
		step()
	return n if client_state(k) == state else -1


## Client k possesses `id` and flies it.
func possess(k: int, id: int) -> bool:
	unit = id
	var _seq: int = rig.clients[k].send_command(Command.possess(rig.slots[k], id))
	return until(k, Prediction.State.PREDICTING, 60) >= 0


func count_events(kind: SimEvent.Kind) -> int:
	return OverlayKit.of_kind(events, kind).size()


## The position of `line` in client k's log, -1 when absent.
func at(k: int, line: String) -> int:
	return log[k].find(line)
