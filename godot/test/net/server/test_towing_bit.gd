extends GdUnitTestSuite
## NET-65 (R0 A-178): the server sets the pilot block TOWING bit exactly while the possessed ship has F_TETHERED (it tows a
## wreck; cargo never sets it), through ServerSession over LocalTransport. A client that joined after the hook (never saw
## the TETHERED pair) reads towing in its first pilot block; NetSimView.dock_state is unchanged by the bit.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")

var _h: int = 0
var _wr: int = 0


func _world() -> SimWorld:
	var w: SimWorld = K.world()
	_h = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	_wr = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0))
	w.store().fwd[_wr] = Sphere.tangent_frame(w.store().pos[_wr]).y
	return w


func _possess(rig: ServerRig, id: int) -> void:
	var _seq: int = rig.clients[0].send_command(Command.possess(rig.slots[0], id))
	for _i: int in 10:
		rig.step()
		if rig.session.possessed_of(rig.slots[0]) == id:
			return


func _towing(cs: ClientSession) -> bool:
	return cs.decoder.pilot.towing


func test_towing_is_set_exactly_while_the_possessed_ship_tows() -> void:
	var w: SimWorld = _world()
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	assert_int(rig.join_all()).is_less(20)
	_possess(rig, w.store().id_of(_h))
	rig.step(3)
	assert_bool(_towing(cs)).is_false()
	w.store().cargo[_h] = 200.0                                           # cargo alone never sets it
	rig.step(3)
	assert_bool(_towing(cs)).is_false()
	assert_int(w.economy().salvage.try_attach(_h, _wr)).is_equal(Salvage.Hook.OK)
	rig.step(3)
	assert_bool(_towing(cs)).is_true()
	assert_int(cs.view().dock_state(w.store().id_of(_h))).is_equal(Protocol.DockState.FLYING)   # byte 11 bit 7 masked off
	assert_int(w.economy().salvage.drop(_h)).is_equal(1)
	rig.step(3)
	assert_bool(_towing(cs)).is_false()
	assert_int(rig.total_malformed()).is_equal(0)


func test_first_pilot_block_of_a_client_that_saw_no_tethered_pair_reports_towing() -> void:
	var w: SimWorld = _world()
	assert_int(w.economy().salvage.try_attach(_h, _wr)).is_equal(Salvage.Hook.OK)   # the hook happened before anyone joined
	var content: ContentSet = WorldTestKit.content()
	var filler: FrameFiller = FrameFiller.new(content, NetDefs.new(content))
	var out: PilotBlock = PilotBlock.new()
	assert_bool(filler.pilot_block(w, w.store().id_of(_h), out)).is_true()
	assert_bool(out.towing).is_true()
	var fresh: PilotBlock = PilotBlock.new()                                      # a decoder with no event history
	assert_bool(fresh.read(out.to_bytes(), 0)).is_true()
	assert_bool(fresh.towing).is_true()
	assert_int(fresh.dock_state).is_equal(Protocol.DockState.FLYING)
	assert_int(w.economy().salvage.drop(_h)).is_equal(1)
	assert_bool(filler.pilot_block(w, w.store().id_of(_h), out)).is_true()
	assert_bool(out.towing).is_false()
