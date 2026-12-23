extends GdUnitTestSuite
## NET-23: COMMANDs that decode are legal wire messages with hostile values, so they go on through the ProtocolValidator into
## the sim. Built from commands that are legal in a live match (current tick, live ids, shipped def ids), half sent as they
## are, the rest with bytes changed. Both rate limits are lifted so the commands reach the state rules.

const K := preload("res://test/unit/sim/economy_test_kit.gd")
const STEP_EVERY: int = 32            ## below CommandValidator.QUEUE_MAX
const REBUILD_EVERY: int = 2000       ## a fresh match: ore, units and ids back
const MUST_APPLY: Array[Command.Kind] = [Command.Kind.ORDER, Command.Kind.BUILD, Command.Kind.PRODUCE,
		Command.Kind.CANCEL_PRODUCE, Command.Kind.SET_RALLY, Command.Kind.TOGGLE_AUTO_REPLENISH, Command.Kind.POSSESS,
		Command.Kind.RELEASE, Command.Kind.SET_ADJUTANT]

var _log: FuzzLog
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _rig: ServerRig
var _templates: Array[Command] = []


func before_test() -> void:
	_log = FuzzLog.install()
	_rng.seed = 2399


func after_test() -> void:
	_log.uninstall()


func test_commands_with_hostile_values_reach_the_sim_without_errors() -> void:
	var applied: PackedInt32Array = PackedInt32Array()
	var _r: int = applied.resize(CommandCodec.KIND_COUNT)
	var reached: int = 0
	var sent: int = 0
	var i: int = 0
	_rebuild()
	while sent < NetFuzz.MUTATIONS:
		var b: PackedByteArray = _packet(i)
		i += 1
		if CommandCodec.decode_message(b) == null:
			continue
		sent += 1
		var s: ServerSession = _rig.session
		var p: ServerPeer = s.peers()[0]
		var passed: int = s.validator().checked - s.validator().rejected
		var done: int = s.commands_applied
		_unlimit(p.link)
		var _v: int = p.link.on_packet(Protocol.CH_CONTROL, b, i)
		ServerIngress.pump_link(s, p, i, _rig.world.tick())
		reached += s.validator().checked - s.validator().rejected - passed
		applied[b[CommandCodec.OFF_KIND]] += s.commands_applied - done
		if sent % STEP_EVERY == 0:
			_rig.step()
		if sent % REBUILD_EVERY == 0:
			_rebuild()
		if _log.errors > 0 or _log.script_errors > 0:
			fail("mutation %d raised: %s: %s" % [i, _log.first, b.hex_encode()])
			return
	var total: int = 0
	for n: int in applied:
		total += n
	print("FUZZ commands sent=%d reached_sim=%d applied=%d by_kind=%s" % [sent, reached, total, str(applied)])
	assert_int(reached).is_greater(sent / 2)
	assert_int(total).is_greater(sent / 4)
	for kind: Command.Kind in MUST_APPLY:
		assert_int(applied[kind]).override_failure_message("no %s was applied" % Command.Kind.find_key(kind)).is_greater(100)


func _rebuild() -> void:
	var w: SimWorld = K.solo_world()
	var dart: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0, 100.0), Vector3(0.0, 60.0, 0.0))
	_rig = ServerRig.new(w, WorldTestKit.content())
	var _cs: ClientSession = _rig.add_client(0, 0)
	var _steps: int = _rig.join_all()
	_open(_rig.session.peers()[0].link)
	var yard: int = 0
	for id: int in w.view().visible_ids(0):
		if w.view().def_id(id) == K.def(&"shipyard"):
			yard = id
	assert_int(yard).is_not_equal(0)
	var move: OrderSpec = OrderSpec.new()
	move.kind = OrderSpec.Kind.MOVE
	move.point = WorldTestKit.at(500.0, 200.0)
	var patrol: OrderSpec = OrderSpec.new()
	patrol.kind = OrderSpec.Kind.PATROL
	patrol.points = PackedVector3Array([move.point, WorldTestKit.at(300.0, -200.0)])
	var roster: PackedInt32Array = PackedInt32Array([K.def(&"dart"), 2])
	_templates = [
		Command.order(0, PackedInt32Array([dart]), move),
		Command.order(0, PackedInt32Array([dart]), patrol),
		Command.set_rally(0, yard, patrol.points[1]),
		Command.build(0, K.def(&"solar_array"), K.cell_west(250.0), 0),
		Command.build(0, K.def(&"solar_array"), K.cell_west(330.0), 1),
		Command.produce(0, yard, K.def(&"dart"), 1),
		CommandPayload.cancel_produce(0, yard, 0),
		CommandPayload.cancel_build(0, yard),
		Command.set_rally(0, yard, move.point),
		Command.toggle_auto_replenish(0, yard, true, roster),
		Command.possess(0, dart),
		Command.release(0),
		Command.set_adjutant(0, true, 2, 0),
		CommandPayload.simple(0, Command.Kind.REQUEST_POSSESS, dart),
		CommandPayload.handover(0, dart, 1),
		CommandPayload.simple(0, Command.Kind.SURRENDER, 0),
	]


## The wire message of the next template: as it is (4 in 8), one payload or target byte changed (3 in 8), or mutated as a
## whole like the other sweeps (1 in 8).
func _packet(i: int) -> PackedByteArray:
	var b: PackedByteArray = CommandCodec.encode_message(i, _rig.world.tick(), _templates[i % _templates.size()])
	var how: int = _rng.randi_range(0, 7)
	if how >= 4 and how <= 6:
		var from: int = CommandCodec.HEADER_BYTES if b.size() > CommandCodec.HEADER_BYTES else CommandCodec.OFF_TARGET
		var to: int = b.size() - 1 if b.size() > CommandCodec.HEADER_BYTES else CommandCodec.OFF_TARGET + 3
		b[_rng.randi_range(from, to)] = _rng.randi() & 0xFF
	elif how == 7:
		return FuzzSeeds.next(_rng, Protocol.COMMAND, [b], 0)
	return b


## Lifts the link's command, packet, byte and strike limits (04 s11.4; the flood test covers them).
func _open(link: ClientLink) -> void:
	var lim: LinkLimits = LinkLimits.new()
	lim.command_per_s = 1e12
	lim.command_burst = 1e12
	lim.packets_per_s = 1e12
	lim.packet_burst = 1e12
	lim.bytes_per_s = 1e12
	lim.byte_burst = 1e12
	lim.strike_limit = 1 << 30
	var fresh: ClientLink = ClientLink.new(link.conn, link.transport, lim, 0)
	link.limits = lim
	link._commands = fresh._commands
	link._packets = fresh._packets
	link._bytes = fresh._bytes


## Link back to PLAYING, and the sim's own token bucket full (04 s11.3 COMMAND 10/s, burst 30).
func _unlimit(link: ClientLink) -> void:
	link.state = ClientLink.State.PLAYING
	link.last_seq = -1
	var sim: CommandValidator = _rig.world._validator
	var tokens: PackedInt32Array = sim._tokens
	tokens.fill(1 << 30)
	sim._tokens = tokens
