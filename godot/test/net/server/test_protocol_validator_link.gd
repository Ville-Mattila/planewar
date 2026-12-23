extends GdUnitTestSuite
## NET-16 end to end (04 s11.3, s11.4; ServerIngress): commands travel client -> ClientLink -> ProtocolValidator -> SimWorld.
## A placement rejection carries the Build.Reject in COMMAND_RESULT.detail and never strikes; abuse strikes the link and 20
## strikes inside 60 s kick it (ADMIN_NOTICE); INPUT packets with reserved bytes strike once per 100.

const C := CommandResult.Code

var _results: Array[PackedByteArray] = []
var _notices: int = 0


func _rig() -> ServerRig:
	var w: SimWorld = WorldTestKit.world()
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 600.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var _a: ClientSession = rig.add_client(0, 0)
	var _ep: int = rig.endpoints[0].packet.connect(_on_packet)
	rig.join_all()
	assert_int(rig.clients[0].state).is_equal(ClientSession.State.PLAYING)
	return rig


func _on_packet(_conn: int, channel: int, bytes: PackedByteArray) -> void:
	if channel == Protocol.CH_CONTROL and not bytes.is_empty() and bytes[0] == Protocol.COMMAND_RESULT:
		_results.append(bytes)
	elif channel == Protocol.CH_CONTROL and not bytes.is_empty() and bytes[0] == Protocol.ADMIN_NOTICE:
		_notices += 1


func _link(rig: ServerRig) -> ClientLink:
	return rig.session.peer_of_slot(0).link


func test_placement_rejection_carries_the_build_reject_detail_and_no_strike() -> void:
	var rig: ServerRig = _rig()
	var pad: int = WorldTestKit.def_id(&"pad")
	var _seq: int = rig.clients[0].send_command(Command.build(0, pad, 1234, 1))
	rig.step(2)
	assert_int(_results.size()).is_equal(1)
	assert_int(_results[0][3]).is_equal(C.REJECTED_PLACEMENT)
	assert_int(_results[0][4]).is_equal(Build.Reject.PREREQ)                 # the sim's 13-reason detail, unchanged
	assert_int(_link(rig).strikes).is_equal(0)


func test_layout_abuse_is_rejected_before_the_sim_and_struck() -> void:
	var rig: ServerRig = _rig()
	var pad: int = WorldTestKit.def_id(&"pad")
	var _seq: int = rig.clients[0].send_command(Command.build(0, pad, 1234, 3))              # fine: reaches Build.can_place
	var _seq2: int = rig.clients[0].send_command(CommandPayload.cancel_build(0, EntityId.make(900, 5)))   # dead target: no strike
	var enemy_core: int = rig.world.view().structures()[0]
	for id: int in rig.world.view().structures():
		if rig.world.view().team(id) == 1:
			enemy_core = id
	var _seq3: int = rig.clients[0].send_command(Command.set_rally(0, enemy_core, WorldTestKit.at(300.0)))   # a foreign factory: strike
	rig.step(3)
	assert_int(_link(rig).strikes).is_equal(1)
	assert_int(rig.session.commands_rejected).is_equal(3)
	var codes: PackedInt32Array = PackedInt32Array()
	for r: PackedByteArray in _results:
		var _p: bool = codes.push_back(r[3])
	assert_array(Array(codes)).contains([C.REJECTED_PLACEMENT, C.REJECTED_DEAD, C.REJECTED_NOT_OWNER])


func test_twenty_strikes_inside_a_minute_kick_the_link() -> void:
	var rig: ServerRig = _rig()
	var enemy_core: int = 0
	for id: int in rig.world.view().structures():
		if rig.world.view().team(id) == 1:
			enemy_core = id
	var link: ClientLink = _link(rig)
	for _i: int in rig.session.limits.strike_limit - 1:
		var _seq: int = rig.clients[0].send_command(Command.set_rally(0, enemy_core, WorldTestKit.at(300.0)))
	rig.step(3)
	assert_int(link.strikes).is_equal(19)
	assert_int(link.state).is_equal(ClientLink.State.PLAYING)           # 19: not yet
	assert_int(_notices).is_equal(0)
	var _seq2: int = rig.clients[0].send_command(Command.set_rally(0, enemy_core, WorldTestKit.at(300.0)))
	rig.step(2)
	assert_int(link.strikes).is_equal(20)
	assert_int(link.close_reason).is_equal(ClientLink.CloseReason.KICKED)
	assert_int(_notices).is_equal(1)


func test_reserved_input_bytes_strike_the_link_once_per_100_packets() -> void:
	var rig: ServerRig = _rig()
	var list: Array[PilotInput] = [PilotInput.new()]
	for i: int in 100:
		var base: int = rig.world.tick() + 1
		var b: PackedByteArray = InputCodec.encode(rig.session.epoch_of(0), base, 0, list, 1)
		b[InputCodec.HEADER_BYTES + 5] = 7
		rig.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_INPUT, b, false)
		rig.step()
	assert_int(_link(rig).strikes).is_equal(1)


func test_competing_requests_do_not_make_an_honest_handover_forged() -> void:
	var w: SimWorld = WorldTestKit.world()
	w.add_player(4, 0, &"", PlayerTable.KIND_HUMAN)
	w.add_player(3, 0, &"", PlayerTable.KIND_HUMAN)
	var ship: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(500.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var _p: ClientSession = rig.add_client(0, 0)       # P pilots
	var _a: ClientSession = rig.add_client(3, 0)       # A and B request
	var _b: ClientSession = rig.add_client(4, 0)
	var ep: int = rig.endpoints[0].packet.connect(_on_packet)
	rig.join_all()
	assert_int(w.apply_command(Command.possess(0, ship)).code).is_equal(C.ACCEPTED)
	rig.step(2)
	var _seq: int = rig.clients[1].send_command(CommandPayload.simple(3, Command.Kind.REQUEST_POSSESS, ship))
	rig.step(2)
	var _seq2: int = rig.clients[2].send_command(CommandPayload.simple(4, Command.Kind.REQUEST_POSSESS, ship))   # the sim refuses: A holds it
	rig.step(2)
	var link: ClientLink = rig.session.peer_of_slot(0).link
	var _seq3: int = rig.clients[0].send_command(CommandPayload.handover(0, ship, 3))
	rig.step(3)
	assert_int(link.strikes).is_equal(0)
	assert_int(w.view().possessor(ship)).is_equal(3)
	assert_int(ep).is_equal(OK)
	for r: PackedByteArray in _results:
		assert_int(r[3]).is_not_equal(C.REJECTED_NO_RIGHTS)
