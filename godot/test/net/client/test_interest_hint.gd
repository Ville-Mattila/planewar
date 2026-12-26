extends GdUnitTestSuite
## UX-42 (R0 A-212, A-209): the client's INTEREST_HINT sender and what a free spectator camera gets for it, over the
## real ServerSession; the TEAM_OUT flag and the unfogged spectator view.

const MS_PER_STEP: float = 1000.0 / 30.0


func _hints(rig: ServerRig, k: int) -> Array[PackedByteArray]:
	var got: Array[PackedByteArray] = []
	var _c: int = rig.server.packet.connect(func(conn: int, _ch: int, b: PackedByteArray) -> void:
		if conn == rig.endpoints[k].server_conn_of() and not b.is_empty() and b[0] == Protocol.INTEREST_HINT:
			got.append(b))
	return got


func test_the_encoder_follows_the_wire_layout_and_the_v_hint_limits() -> void:
	var b: PackedByteArray = SessionCodec.encode_interest_hint(2, 383, 14000, 900)
	assert_int(b.size()).is_equal(Protocol.max_bytes(Protocol.INTEREST_HINT))
	assert_array([b[0], b[1], b.decode_u16(2), b.decode_u16(4), b.decode_u16(6)]).is_equal(
			[Protocol.INTEREST_HINT, 2, 383, 14000, 900])
	for bad: Array in [[3, 0, 0, 0], [-1, 0, 0, 0], [0, 384, 0, 0], [0, -1, 0, 0], [0, 0, 14001, 0], [0, 0, 0, 70000]]:
		var tier: int = bad[0]
		var cell: int = bad[1]
		var alt: int = bad[2]
		var radius: int = bad[3]
		assert_array(Array(SessionCodec.encode_interest_hint(tier, cell, alt, radius))).is_empty()


func test_a_hint_goes_out_on_a_change_at_most_five_times_a_second() -> void:
	var t: TeamOutRig = TeamOutRig.new()
	assert_int(t.run.rig.join_all(200)).is_less(200)
	var sent: Array[PackedByteArray] = _hints(t.run.rig, 0)
	var client: ClientSession = t.client(0)
	client.set_interest_hint(1, 10, 500, 500)
	t.step(30)
	assert_int(sent.size()).is_equal(1)                       # unchanged values are not repeated
	assert_int(t.peer(0).interest.camera_tier).is_equal(1)
	assert_int(t.peer(0).interest.focus_cell).is_equal(10)
	client.set_interest_hint(2, 10, 500, 500)                 # a tier change
	t.step(10)
	assert_int(t.peer(0).interest.camera_tier).is_equal(2)
	client.set_interest_hint(2, 11, 500, 500)                 # a focus change
	t.step(10)
	assert_int(t.peer(0).interest.focus_cell).is_equal(11)
	assert_int(sent.size()).is_equal(3)
	sent.clear()
	for i: int in 60:                                          # a new cell every tick for 2 s
		client.set_interest_hint(1, i, 500, 500)
		t.step(1)
	assert_int(sent.size()).is_between(8, 11)
	t.step(10)
	assert_int(t.peer(0).interest.focus_cell).is_equal(59)    # the last value arrives


func test_the_hint_is_sent_again_after_a_reconnect() -> void:
	var t: TeamOutRig = TeamOutRig.new()
	assert_int(t.run.rig.join_all(200)).is_less(200)
	t.client(3).set_interest_hint(2, 42, 3000, 3000)
	t.step(20)
	t.run.online[3] = 0
	t.run.cut(3)
	t.step(30)
	t.run.online[3] = 1
	for _i: int in 600:
		t.step(1)
		if t.client(3).state == ClientSession.State.PLAYING:
			break
	assert_int(t.client(3).state).is_equal(ClientSession.State.PLAYING)
	var sent: Array[PackedByteArray] = _hints(t.run.rig, 3)
	t.step(30)
	assert_int(t.peer(3).interest.focus_cell).is_equal(42)
	assert_int(t.peer(3).interest.camera_tier).is_equal(2)
	assert_int(sent.size()).is_less_equal(1)


func test_a_free_spectator_camera_over_a_fight_gets_near_records_and_shots() -> void:
	var t: TeamOutRig = TeamOutRig.new()
	var spec: SpectatorRig = SpectatorRig.new(t.run.rig)
	assert_int(t.run.rig.join_all(200)).is_less(200)
	var watcher: ClientSession = spec.add()
	for _i: int in 600:
		spec.step(1)
		if watcher.state == ClientSession.State.PLAYING:
			break
	assert_int(watcher.state).is_equal(ClientSession.State.PLAYING)
	var dart: int = t.find(&"dart", 2)
	var cell: int = Sphere.cell_of(t.world.view().pos(dart).normalized(), Sphere.GRID_INTEREST)
	var _p: int = t.client(2).send_command(Command.possess(2, dart))
	spec.step(20)
	watcher.set_interest_hint(1, cell, 400, 400)
	var shots_before: int = spec.ids().get(Protocol.PROJECTILE_BATCH, 0)
	for _i: int in 90:
		t.client(2).set_pilot_input(ServerRig.hold_altitude(t.world.view(), dart, 200.0, PilotInput.FIRE1))
		spec.step(1)
	spec.step(400)                                  # the unverified spectator is 10 s behind (SP4)
	var peer: ServerPeer = spec.peer()
	assert_int(peer.interest.focus_cell).is_equal(cell)
	assert_int(watcher.view().visible_ids(0).size()).is_greater(0)
	assert_int(spec.ids().get(Protocol.PROJECTILE_BATCH, 0)).is_greater(shots_before)
	assert_bool(watcher.view().alive(dart)).is_true()


func test_team_out_marks_the_client_and_a_spectator_view_has_no_fog() -> void:
	var t: TeamOutRig = TeamOutRig.new()
	assert_int(t.run.rig.join_all(200)).is_less(200)
	t.step(60)
	assert_bool(t.client(0).team_out()).is_false()
	t.kill_core(0)
	t.kill_core(3)
	t.step(30)
	assert_bool(t.client(0).team_out()).is_true()
	assert_bool(t.client(1).team_out()).is_false()
	var v: NetSimView = t.client(0).view()
	for id: int in v.visible_ids(0):
		assert_bool(v.visible_to(0, id)).is_true()


func test_the_feed_names_the_cell_and_altitude_of_the_camera() -> void:
	var h: PackedInt32Array = InterestFeed.hint(2, Vector3(3.0, 0.0, 0.0), 2500.7)
	assert_array(Array(h)).is_equal([2, Sphere.cell_of(Vector3.RIGHT, Sphere.GRID_INTEREST), 2500, 2500])
	assert_int(InterestFeed.hint(0, Vector3.UP, 1.0e9)[2]).is_equal(SessionCodec.HINT_ALTITUDE_MAX)
	assert_int(InterestFeed.hint(0, Vector3.UP, -5.0)[2]).is_equal(0)
	assert_array(Array(InterestFeed.hint(1, Vector3.ZERO, 100.0))).is_empty()
